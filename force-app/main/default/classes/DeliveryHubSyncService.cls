/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description REST Resource for receiving inbound synchronization payloads from the Mothership.
 * This class acts as the public entry point for the Delivery Hub integration.
 * V2 Architecture: Supports DAG routing and multi-tenant data segregation.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.StdCyclomaticComplexity, PMD.AvoidGlobalModifier')
@RestResource(urlMapping='/deliveryhub/v1/sync/*')
global without sharing class DeliveryHubSyncService {

    /**
     * @description Lookback window for gateway-level echo suppression. Outbound
     * SyncItems older than this are NOT considered evidence of a round-trip
     * echo. 300s (5 min) catches any in-flight loop (which closes in seconds)
     * while preventing the GlobalSourceId-keyed check from permanently
     * blocking legitimate later inbounds for already-synced records.
     */
    @TestVisible
    private static final Integer ECHO_SUPPRESSION_WINDOW_SECONDS = 300;

    /**
     * @description Minimum minutes between LastInboundSyncDateTime__c writes per
     * sender entity. Keeps the stamp fresh for health displays while avoiding a
     * NetworkEntity row-lock on every pushed item during sync bursts.
     */
    @TestVisible
    private static final Integer INBOUND_STAMP_THROTTLE_MINUTES = 5;

    /**
     * @description Handles incoming HTTP POST requests containing sync payloads (The Push Flow).
     * Identifies the object type from the URL path and delegates processing to the ingestor.
     * Requires an X-Api-Key header matching a Connected NetworkEntity's ApiKeyTxt__c
     * (a missing key is rejected with 401), and refuses everything with 503 while
     * the org sync kill switch (DisableSyncCaptureDateTime__c) is stamped.
     * URL Pattern Example: /services/apexrest/delivery/deliveryhub/v1/sync/WorkItem__c
     */
    @HttpPost
    global static void handleIncomingSync() {
        RestRequest req = RestContext.request;
        RestResponse res = RestContext.response;

        try {
            // 00. Org kill switch (DisableSyncCaptureDateTime__c, the same stamp
            // DeliverySyncEngine.captureChanges honors for outbound). While sync
            // is frozen, inbound pushes are refused and nothing is ingested.
            if (isSyncFrozen()) {
                res.statusCode = 503;
                res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{
                    'error' => 'Sync is disabled on this org.'
                }));
                return;
            }

            // 0. API Key Validation (required)
            if (!validateSyncApiKey(req, res)) {
                return; // Response already set
            }

            // 0b. Rate limiting (opt-in — only active when SyncApiRateLimitNumber__c is set)
            DeliveryHubSettings__c rlSettings = DeliveryHubSettings__c.getOrgDefaults();
            if (rlSettings != null && rlSettings.SyncApiRateLimitNumber__c != null) {
                String apiKeyOrEntityId = req.headers.get('X-Api-Key');
                if (String.isBlank(apiKeyOrEntityId)) {
                    apiKeyOrEntityId = 'anonymous';
                }
                Integer syncRateLimit = (Integer) rlSettings.SyncApiRateLimitNumber__c;
                if (DeliveryRateLimitService.isRateLimited(apiKeyOrEntityId, 'SyncAPI', syncRateLimit, 1)) {
                    res.statusCode = 429;
                    res.addHeader('Retry-After', '3600');
                    res.responseBody = Blob.valueOf('{"error":"Rate limit exceeded"}');
                    return;
                }
                DeliveryRateLimitService.recordRequest(apiKeyOrEntityId, 'SyncAPI');
            }

            // 0c. HMAC signature verification (optional — only when entity has a secret)
            String hmacApiKey = req.headers.get('X-Api-Key');
            if (String.isNotBlank(hmacApiKey)) {
                List<NetworkEntity__c> hmacEntities = [
                    SELECT Id, HmacSecretTxt__c
                    FROM NetworkEntity__c
                    WHERE ApiKeyTxt__c = :hmacApiKey
                    AND ConnectionStatusPk__c = 'Connected'
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
                if (!hmacEntities.isEmpty() && String.isNotBlank(hmacEntities[0].HmacSecretTxt__c)) {
                    String signature = req.headers.get('X-Signature');
                    String body = req.requestBody != null ? req.requestBody.toString() : '';
                    if (!DeliveryCryptoService.verifyHMAC(hmacEntities[0].HmacSecretTxt__c, body, signature)) {
                        res.statusCode = 401;
                        res.responseBody = Blob.valueOf('{"error":"Invalid signature"}');
                        return;
                    }
                }
            }

            // 1. Identify Object Type from URL
            String objectType = req.requestURI.substring(req.requestURI.lastIndexOf('/') + 1);

            // 2. Parse Body
            String jsonBody = req.requestBody.toString();
            if (String.isBlank(jsonBody)) {
                res.statusCode = 400;
                res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{ 'error' => 'Empty Payload' }));
                return;
            }

            // Gateway-level echo suppression: if we very recently sent an outbound
            // carrying this same X-Global-Source-Id, treat the inbound as the
            // round-trip echo and drop it.
            //
            // CRITICAL: bound the lookup by a short time window. GlobalSourceId
            // is the per-RECORD source Id (not a per-event Id), so once any
            // record has been synced bidirectionally even once, BOTH orgs
            // permanently have outbound SyncItems carrying that GlobalSourceId.
            // Without a time window every legitimate later inbound for that
            // record gets falsely classified as an echo and silently dropped —
            // exactly the failure mode that caused multi-day client-prod ↔ Nimba
            // drift before this fix.
            //
            // Real loops complete within seconds (Queueable retries take ~1s).
            // ECHO_SUPPRESSION_WINDOW_SECONDS gives a generous safety margin
            // while ensuring stale outbounds can't permanently block sync.
            String incomingGlobalSourceId = req.headers.get('X-Global-Source-Id');
            if (String.isNotBlank(incomingGlobalSourceId)) {
                Datetime echoCutoff = Datetime.now().addSeconds(-ECHO_SUPPRESSION_WINDOW_SECONDS);
                Integer echoCount = [
                    SELECT Count() FROM SyncItem__c
                    WHERE GlobalSourceIdTxt__c = :incomingGlobalSourceId
                    AND DirectionPk__c = 'Outbound'
                    AND CreatedDate >= :echoCutoff
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
                if (echoCount > 0) {
                    res.statusCode = 200;
                    res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{ 'status' => 'Echo suppressed', 'globalSourceId' => incomingGlobalSourceId }));
                    return;
                }
            }

            Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);

            // 2b. Connection Approval Gate: Reject sync from Pending Approval entities
            // (NetworkEntity__c inbound is exempt — that IS the handshake itself)
            if (!objectType.endsWithIgnoreCase('NetworkEntity__c')) {
                String senderOrgId = (String) payload.get('SenderOrgId');
                if (String.isNotBlank(senderOrgId) && isSenderPendingApproval(senderOrgId)) {
                    res.statusCode = 403;
                    res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{
                        'error' => 'Connection pending approval'
                    }));
                    return;
                }
            }

            // 2c. Depth-probe protocol branch: pseudo-objectType used for
            //     audit-chain probes. Bypasses the regular ingestor and returns
            //     the local fulfillment-chain segment directly as HTTP 200.
            if (objectType.equalsIgnoreCase('DepthProbeMessage')) {
                String probeResponse = DeliveryDepthProbeService.handleInboundProbe(payload);
                res.statusCode = 200;
                res.responseBody = Blob.valueOf(probeResponse);
                return;
            }

            // 3. Hand off to Ingestor
            Id processedId = DeliverySyncItemIngestor.processInboundItem(objectType, payload);

            // 3b. Stamp the sender's inbound timestamp. Historically only the
            // pull-path poller (DeliveryHubPoller) wrote LastInboundSyncDateTime__c,
            // so push-fed orgs displayed a months-stale "last inbound" while pushes
            // were landing fine (the 2026-04-08 client-prod freeze). Best-effort — must
            // never break the ingest that just succeeded.
            stampSenderInboundTimestamp((String) payload.get('SenderOrgId'), req.headers.get('X-Api-Key'));

            // 4. Respond
            res.statusCode = 200;
            res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{ 'status' => 'Success', 'processedId' => String.valueOf(processedId), 'orgId' => UserInfo.getOrganizationId() }));

        } catch (Exception e) {
            res.statusCode = 500;
            res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{ 'error' => e.getMessage() }));
        }
    }

    /**
     * @description Handles incoming HTTP GET requests for the Pull Flow (Passive Hub).
     * Enforces Multi-Tenant Data Segregation via the clientId parameter.
     * Supports opt-in API key validation via X-Api-Key header.
     * URL Pattern Example: /services/apexrest/delivery/deliveryhub/v1/sync/changes?since=1900-01-01+00:00:00&clientId=a03di00000abcde
     */
    @SuppressWarnings('PMD.StdCyclomaticComplexity, PMD.CyclomaticComplexity')
    @HttpGet
    global static void handleOutgoingSync() {
        RestRequest req = RestContext.request;
        RestResponse res = RestContext.response;

        try {
            // Opt-in API Key Validation
            if (!validateSyncApiKey(req, res)) {
                return;
            }

            // Rate limiting (opt-in — only active when SyncApiRateLimitNumber__c is set)
            DeliveryHubSettings__c rlSettings2 = DeliveryHubSettings__c.getOrgDefaults();
            if (rlSettings2 != null && rlSettings2.SyncApiRateLimitNumber__c != null) {
                String apiKeyOrEntityId = req.headers.get('X-Api-Key');
                if (String.isBlank(apiKeyOrEntityId)) {
                    apiKeyOrEntityId = 'anonymous';
                }
                Integer syncRateLimit = (Integer) rlSettings2.SyncApiRateLimitNumber__c;
                if (DeliveryRateLimitService.isRateLimited(apiKeyOrEntityId, 'SyncAPI', syncRateLimit, 1)) {
                    res.statusCode = 429;
                    res.addHeader('Retry-After', '3600');
                    res.responseBody = Blob.valueOf('{"error":"Rate limit exceeded"}');
                    return;
                }
                DeliveryRateLimitService.recordRequest(apiKeyOrEntityId, 'SyncAPI');
            }

            String path = req.requestURI.substring(req.requestURI.lastIndexOf('/') + 1);

            // Health Endpoint: Org-level sync health check (no clientId required)
            if (path.toLowerCase() == 'health') {
                res.statusCode = 200;
                res.responseBody = Blob.valueOf(JSON.serialize(buildHealthResponse()));
                return;
            }

            // Route Validation: Ensure they are hitting the /changes endpoint
            if (path.toLowerCase() != 'changes') {
                res.statusCode = 404;
                res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{ 'error' => 'Endpoint not found. Please use /sync/changes' }));
                return;
            }

            // Extract the 'clientId' parameter (CRITICAL FOR MULTI-TENANCY)
            String clientId = req.params.get('clientId');
            if (String.isBlank(clientId)) {
                res.statusCode = 400;
                res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{ 'error' => 'Missing required parameter: clientId. Cannot authorize data retrieval without identity.' }));
                return;
            }

            // Extract the 'since' datetime parameter
            String sinceParam = req.params.get('since');
            DateTime sinceDate;
            
            if (String.isNotBlank(sinceParam)) {
                try {
                    // Normalize standard URL encoding to Salesforce DateTime format
                    sinceDate = DateTime.valueOf(sinceParam.replace('T', ' '));
                } catch (Exception e) {
                    sinceDate = DateTime.newInstance(1900, 1, 1);
                }
            } else {
                sinceDate = DateTime.newInstance(1900, 1, 1);
            }

            // Query Staged Outbound Items (Poll Mode — client pulls updates)
            // Items with StatusPk__c = 'Staged' are waiting for client poll.
            // Items with StatusPk__c = 'Queued' are being pushed by the processor.
            List<SyncItem__c> items = [
                SELECT Id, ObjectTypePk__c, PayloadTxt__c, CreatedDate
                FROM SyncItem__c
                WHERE DirectionPk__c = 'Outbound'
                AND StatusPk__c = 'Staged'
                AND RequestLookup__c = NULL
                AND CreatedDate > :sinceDate
                AND WorkItemLookup__r.ClientNetworkEntityLookup__c = :clientId
                WITH SYSTEM_MODE
                ORDER BY CreatedDate ASC
                LIMIT 200
            ];

            // Package the waiting items into a clean JSON array
            List<Map<String, Object>> responseList = new List<Map<String, Object>>();
            List<SyncItem__c> itemsToMarkSynced = new List<SyncItem__c>();
            for (SyncItem__c item : items) {
                Map<String, Object> itemData = new Map<String, Object>();
                itemData.put('objectType', item.ObjectTypePk__c);
                itemData.put('payload', item.PayloadTxt__c);
                itemData.put('syncItemId', item.Id);
                itemData.put('createdDate', item.CreatedDate);
                responseList.add(itemData);
                itemsToMarkSynced.add(new SyncItem__c(Id = item.Id, StatusPk__c = 'Synced'));
            }

            // Mark polled items as Synced so they aren't re-delivered
            if (!itemsToMarkSynced.isEmpty()) {
                Database.update(itemsToMarkSynced, AccessLevel.SYSTEM_MODE);
            }

            res.statusCode = 200;
            res.responseBody = Blob.valueOf(JSON.serialize(responseList));

        } catch (Exception e) {
            res.statusCode = 500;
            res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{ 'error' => e.getMessage() }));
        }
    }

    // -------------------------------------------------------------------------
    // Health Check
    // -------------------------------------------------------------------------

    /**
     * @description Builds a health snapshot of the current org's sync state.
     * Returns counts of WorkItems, WorkLogs, total hours, and SyncItem status breakdown.
     * @return A map representing the health JSON response.
     */
    @SuppressWarnings('PMD.ApexCRUDViolation')
    private static Map<String, Object> buildHealthResponse() {
        Map<String, Object> health = new Map<String, Object>();

        // WorkItem count
        health.put('workItems', [SELECT COUNT() FROM WorkItem__c WITH SYSTEM_MODE]);

        // WorkLog count
        health.put('workLogs', [SELECT COUNT() FROM WorkLog__c WITH SYSTEM_MODE]);

        // Total hours from WorkLogs
        AggregateResult[] hoursAgg = [
            SELECT SUM(HoursLoggedNumber__c) totalHours
            FROM WorkLog__c
            WITH SYSTEM_MODE
        ];
        Decimal totalHours = (hoursAgg != null && !hoursAgg.isEmpty() && hoursAgg[0].get('totalHours') != null)
            ? (Decimal) hoursAgg[0].get('totalHours')
            : 0;
        health.put('totalHours', totalHours);

        // SyncItem breakdown by status
        Map<String, Integer> syncItemCounts = new Map<String, Integer>{
            'queued' => 0, 'synced' => 0, 'failed' => 0, 'staged' => 0
        };
        for (AggregateResult ar : [
            SELECT StatusPk__c status, COUNT(Id) cnt
            FROM SyncItem__c
            WITH SYSTEM_MODE
            GROUP BY StatusPk__c
        ]) {
            String status = ((String) ar.get('status'));
            if (String.isNotBlank(status)) {
                syncItemCounts.put(status.toLowerCase(), (Integer) ar.get('cnt'));
            }
        }
        health.put('syncItems', syncItemCounts);

        return health;
    }

    // -------------------------------------------------------------------------
    // Inbound Timestamp Stamping
    // -------------------------------------------------------------------------

    /**
     * @description Stamps LastInboundSyncDateTime__c on the sender's NetworkEntity
     * after a successful push ingest. Matched by SenderOrgId (same 15-char-base LIKE
     * matching as the approval gate), falling back to the X-Api-Key. Throttled to one
     * write per INBOUND_STAMP_THROTTLE_MINUTES per entity to avoid row-lock contention
     * under bursts; all failures are swallowed — timestamp bookkeeping must never
     * break ingest.
     * @param senderOrgId The SenderOrgId from the inbound payload (may be blank)
     * @param apiKey The X-Api-Key header value (may be blank)
     */
    @TestVisible
    private static void stampSenderInboundTimestamp(String senderOrgId, String apiKey) {
        try {
            List<NetworkEntity__c> senders = new List<NetworkEntity__c>();
            if (String.isNotBlank(senderOrgId)) {
                String baseOrgId = senderOrgId.length() >= 15 ? senderOrgId.substring(0, 15) + '%' : senderOrgId;
                senders = [
                    SELECT Id, LastInboundSyncDateTime__c
                    FROM NetworkEntity__c
                    WHERE OrgIdTxt__c LIKE :baseOrgId
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
            }
            if (senders.isEmpty() && String.isNotBlank(apiKey)) {
                senders = [
                    SELECT Id, LastInboundSyncDateTime__c
                    FROM NetworkEntity__c
                    WHERE ApiKeyTxt__c = :apiKey
                    WITH SYSTEM_MODE
                    LIMIT 1
                ];
            }
            if (senders.isEmpty()) {
                return;
            }
            NetworkEntity__c sender = senders[0];
            DateTime throttleCutoff = DateTime.now().addMinutes(-INBOUND_STAMP_THROTTLE_MINUTES);
            if (sender.LastInboundSyncDateTime__c != null && sender.LastInboundSyncDateTime__c > throttleCutoff) {
                return; // Stamp is fresh — skip the write to avoid needless row locks.
            }
            sender.LastInboundSyncDateTime__c = DateTime.now();
            Database.update(sender, AccessLevel.SYSTEM_MODE);
        } catch (Exception ignored) {
            // Best-effort only: a failed stamp must never fail the ingest.
        }
    }

    // -------------------------------------------------------------------------
    // Connection Approval Validation
    // -------------------------------------------------------------------------

    /**
     * @description Checks whether the sender org has a NetworkEntity with Pending Approval status.
     * If so, the sync request should be rejected until the admin approves the connection.
     * @param senderOrgId The Organization ID of the sender
     * @return true if the sender is pending approval, false otherwise
     */
    private static Boolean isSenderPendingApproval(String senderOrgId) {
        if (String.isBlank(senderOrgId)) {
            return false;
        }
        String baseOrgId = senderOrgId.length() >= 15 ? senderOrgId.substring(0, 15) + '%' : senderOrgId;
        List<NetworkEntity__c> entities = [
            SELECT Id, ConnectionStatusPk__c
            FROM NetworkEntity__c
            WHERE (OrgIdTxt__c LIKE :baseOrgId OR RemoteExternalIdTxt__c LIKE :baseOrgId)
            AND ConnectionStatusPk__c = 'Pending Approval'
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        return !entities.isEmpty();
    }

    /**
     * @description True when the org-level sync kill switch is stamped.
     * @return Whether inbound sync must be refused.
     */
    @TestVisible
    private static Boolean isSyncFrozen() {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        return settings != null && settings.DisableSyncCaptureDateTime__c != null;
    }

    // -------------------------------------------------------------------------
    // API Key Validation
    // -------------------------------------------------------------------------

    /**
     * @description Requires an X-Api-Key header matching a Connected
     * NetworkEntity's ApiKeyTxt__c. A request with NO key used to be let
     * through as a "legacy connection", which left the sync endpoint open to
     * anyone who could reach the Site; a missing key is now a 401 like a wrong
     * one. Re-enabling sync therefore needs keys configured on both sides.
     * @param req The incoming REST request
     * @param res The REST response (populated with error if validation fails)
     * @return true if validation passes, false if rejected
     */
    private static Boolean validateSyncApiKey(RestRequest req, RestResponse res) {
        String apiKey = req.headers.get('X-Api-Key');

        if (String.isBlank(apiKey)) {
            res.statusCode = 401;
            res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{
                'error' => 'Missing X-Api-Key header.'
            }));
            return false;
        }

        // Key sent = validate it against NetworkEntity records
        List<NetworkEntity__c> entities = [
            SELECT Id
            FROM NetworkEntity__c
            WHERE ApiKeyTxt__c = :apiKey
            AND ConnectionStatusPk__c = 'Connected'
            WITH SYSTEM_MODE
            LIMIT 1
        ];

        if (entities.isEmpty()) {
            res.statusCode = 401;
            res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, String>{
                'error' => 'Invalid API key or entity not connected.'
            }));
            return false;
        }

        return true;
    }
}