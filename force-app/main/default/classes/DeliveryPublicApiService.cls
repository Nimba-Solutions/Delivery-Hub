/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Public REST API for non-Salesforce clients (websites, apps, other platforms).
 * Authenticates via X-Api-Key header matched against NetworkEntity__c.ApiKeyTxt__c,
 * then delegates to DeliveryPortalController for entity-scoped data access.
 * URL Pattern: /services/apexrest/delivery/deliveryhub/v1/api/{resource}
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.AvoidGlobalModifier')
@RestResource(urlMapping='/deliveryhub/v1/api/*')
global without sharing class DeliveryPublicApiService {

    /** @description Page size for paginated list endpoints (LIMIT cap). */
    private static final Integer FEATURE_TOGGLE_PAGE_SIZE = 50;

    /** @description Handles all GET requests. Routes by resource path after authentication. */
    @HttpGet
    global static void handleGet() {
        try {
            NetworkEntity__c entity = authenticateRequest();
            if (entity == null || !isPortalUserProven()) { return; }

            // Rate limiting (opt-in — only active when PublicApiRateLimitNumber__c is set)
            if (!enforceRateLimit(entity.Id)) { return; }

            String resource = extractResource(RestContext.request.requestURI);
            if (handlePreEntityRoutes(resource)) { return; }
            Id entityId = resolveEffectiveEntity(entity.Id);
            if (entityId == null) { return; }
            routeGet(resource, entityId);
        } catch (AuraHandledException e) {
            sendError(400, e.getMessage());
        } catch (Exception e) {
            sendError(500, e.getMessage());
        }
    }

    /**
     * @description Handles all PATCH requests. Routes by resource path after authentication.
     *              Currently only used by the dev-loop mirror route
     *              (scratch-orgs/{id}) — added for PR 9 / Layer 6.
     */
    @HttpPatch
    global static void handlePatch() {
        try {
            NetworkEntity__c entity = authenticateRequest();
            if (entity == null || !isPortalUserProven()) { return; }

            // Rate limiting (opt-in — only active when PublicApiRateLimitNumber__c is set).
            // Mirrors the gate in handleGet / handlePost; the PATCH path was previously
            // ungated, letting an attacker with a valid X-Api-Key issue unlimited state-
            // mutation calls on /scratch-orgs/{id}. Audit:
            // docs/audits/rest-api-surface-review-2026-05-21.md §3.
            if (!enforceRateLimit(entity.Id)) { return; }

            String resource = extractResource(RestContext.request.requestURI);
            String jsonBody = RestContext.request.requestBody != null ? RestContext.request.requestBody.toString() : '';
            if (String.isBlank(jsonBody)) { sendError(400, 'Request body is required.'); return; }
            if (resource.startsWith('scratch-orgs/')) {
                patchScratchOrg(resource, jsonBody);
                return;
            }
            sendError(404, 'Unknown resource: ' + resource);
        } catch (AuraHandledException e) {
            sendError(400, e.getMessage());
        } catch (Exception e) {
            sendError(500, e.getMessage());
        }
    }

    /** @description Handles all POST requests. Routes by resource path after authentication. */
    @HttpPost
    global static void handlePost() {
        try {
            NetworkEntity__c entity = authenticateRequest();
            if (entity == null || !isPortalUserProven()) { return; }

            // Rate limiting (opt-in — only active when PublicApiRateLimitNumber__c is set)
            if (!enforceRateLimit(entity.Id)) { return; }

            String resource = extractResource(RestContext.request.requestURI);
            String jsonBody = RestContext.request.requestBody != null ? RestContext.request.requestBody.toString() : '';
            if (String.isBlank(jsonBody)) { sendError(400, 'Request body is required.'); return; }
            // PR 9 / Layer 6 — the dev-loop mirror route is developer-tooling
            // scoped and skips the per-entity resolver (no portal user / no
            // entity scoping). Auth is the X-Api-Key check above.
            if (resource == 'scratch-orgs') {
                postScratchOrg(jsonBody);
                return;
            }
            Id entityId = resolveEffectiveEntity(entity.Id);
            if (entityId == null) { return; }
            routePost(resource, jsonBody, entityId);
        } catch (AuraHandledException e) {
            sendError(400, e.getMessage());
        } catch (Exception e) {
            sendError(500, e.getMessage());
        }
    }

    // ── GET Routing ────────────────────────────────────────────────────

    private static Boolean handlePreEntityRoutes(String resource) {
        if (resource == 'my-entities') {
            String email = getPortalEmail();
            if (String.isBlank(email)) { sendError(400, 'X-Portal-User header is required.'); return true; }
            sendSuccess(DeliveryPortalAccessService.getEntitiesForEmail(email));
            return true;
        }
        if (resource == 'portal-users') {
            String email = getPortalEmail();
            if (String.isBlank(email)) { sendError(400, 'X-Portal-User header is required.'); return true; }
            sendSuccess(DeliveryPortalAccessService.getPortalUsersByEntity(email));
            return true;
        }
        return false;
    }

    private static void routeGet(String resource, Id entityId) {
        if (routeGetCore(resource, entityId)) { return; }
        if (routeGetExtended(resource, entityId)) { return; }
        if (routeGetMonitoring(resource, entityId)) { return; }
        sendError(404, 'Unknown resource: ' + resource);
    }

    private static Boolean routeGetCore(String resource, Id entityId) {
        if (resource == 'dashboard') { sendSuccess(DeliveryPortalController.getPortalDashboard(entityId)); return true; }
        if (resource == 'work-items') { getWorkItems(entityId); return true; }
        if (resource.startsWith('work-items/')) { getWorkItemDetail(resource, entityId); return true; }
        if (resource == 'activity-feed') { getActivityFeed(entityId); return true; }
        if (resource == 'conversations') { getConversations(entityId); return true; }
        return false;
    }

    private static Boolean routeGetExtended(String resource, Id entityId) {
        if (resource == 'pending-approvals') { getPendingApprovals(entityId); return true; }
        if (resource == 'work-logs') { getWorkLogs(entityId); return true; }
        if (resource == 'files') { getFiles(entityId); return true; }
        if (resource == 'board-summary') { getBoardSummary(entityId); return true; }
        if (resource == 'documents') { sendSuccess(DeliveryDocumentController.getDocumentsForEntity(entityId)); return true; }
        if (resource.startsWith('documents/')) { getDocumentByToken(resource); return true; }
        // Feature cockpit endpoints (PR 8) — org-wide, not entity-scoped. The
        // API key still authenticates the caller via authenticateRequest(); the
        // feature toggle registry isn't per-tenant.
        if (resource == 'feature-toggle-requests') { getFeatureToggleRequests(); return true; }
        return false;
    }

    /**
     * @description Third routing tier — monitoring + onboarding read endpoints.
     *              Kept separate from routeGetExtended so neither router method
     *              accrues excessive cyclomatic complexity.
     * @param resource Path segment after /api/.
     * @param entityId The authenticated (or delegated) NetworkEntity__c.Id.
     * @return true if a monitoring route was matched and handled.
     */
    private static Boolean routeGetMonitoring(String resource, Id entityId) {
        // Watcher health — entity-scoped slice of the org-wide digest.
        if (resource == 'watcher-health') { getWatcherHealth(entityId); return true; }
        // Onboarding progress — subject-scoped via the X-Portal-User header.
        if (resource == 'onboarding-progress') { getOnboardingProgress(); return true; }
        return false;
    }

    private static void getDocumentByToken(String resource) {
        String token = resource.substringAfter('documents/');
        sendSuccess(DeliveryDocumentController.getDocumentByToken(token));
    }

    private static void getWorkItems(Id entityId) {
        sendSuccess(DeliveryPortalController.getPortalWorkItems(entityId, RestContext.request.params.get('status')));
    }

    private static void getWorkItemDetail(String resource, Id entityId) {
        String workItemId = resource.substringAfter('work-items/');
        try {
            sendSuccess(DeliveryPortalController.getPortalWorkItemDetail(workItemId, entityId));
        } catch (Exception e) {
            sendError(403, 'Access denied.');
        }
    }

    private static void getActivityFeed(Id entityId) {
        String filterType = RestContext.request.params.get('filterType');
        if (String.isBlank(filterType)) { filterType = 'all'; }
        sendSuccess(DeliveryActivityFeedController.getActivityFeed(
            filterType, getPageOffset(), entityId, null, null, null
        ));
    }

    private static void getConversations(Id entityId) {
        sendSuccess(DeliveryActivityFeedController.getConversations(getPageOffset(), entityId));
    }

    private static void getPendingApprovals(Id entityId) {
        sendSuccess(DeliveryActivityFeedController.getPendingApprovals(getPageOffset(), entityId));
    }

    private static void getWorkLogs(Id entityId) {
        String workItemIdParam = RestContext.request.params.get('workItemId');
        List<WorkLog__c> logs;
        if (String.isNotBlank(workItemIdParam)) {
            Id wiId = Id.valueOf(workItemIdParam);
            logs = [
                SELECT Id, WorkItemLookup__c, WorkItemLookup__r.Name, WorkItemLookup__r.BriefDescriptionTxt__c,
                       HoursLoggedNumber__c, WorkDateDate__c, WorkDescriptionTxt__c,
                       StatusPk__c, CreatedDate, CreatedBy.Name
                FROM WorkLog__c
                WHERE WorkItemLookup__c = :wiId AND WorkItemLookup__r.ClientNetworkEntityLookup__c = :entityId
                WITH SYSTEM_MODE ORDER BY WorkDateDate__c DESC, CreatedDate DESC LIMIT 200
            ];
        } else {
            logs = [
                SELECT Id, WorkItemLookup__c, WorkItemLookup__r.Name, WorkItemLookup__r.BriefDescriptionTxt__c,
                       HoursLoggedNumber__c, WorkDateDate__c, WorkDescriptionTxt__c,
                       StatusPk__c, CreatedDate, CreatedBy.Name
                FROM WorkLog__c
                WHERE WorkItemLookup__r.ClientNetworkEntityLookup__c = :entityId
                WITH SYSTEM_MODE ORDER BY CreatedDate DESC LIMIT 200
            ];
        }
        List<Map<String, Object>> result = new List<Map<String, Object>>();
        for (WorkLog__c wl : logs) {
            result.add(buildWorkLogMap(wl));
        }
        sendSuccess(result);
    }

    private static Map<String, Object> buildWorkLogMap(WorkLog__c wl) {
        return new Map<String, Object>{
            'id' => wl.Id, 'workItemId' => wl.WorkItemLookup__c,
            'workItemName' => wl.WorkItemLookup__r.Name,
            'workItemTitle' => wl.WorkItemLookup__r.BriefDescriptionTxt__c,
            'hours' => wl.HoursLoggedNumber__c, 'workDate' => wl.WorkDateDate__c,
            'description' => wl.WorkDescriptionTxt__c, 'status' => wl.StatusPk__c,
            'userName' => wl.CreatedBy.Name, 'createdDate' => wl.CreatedDate
        };
    }

    private static void getFiles(Id entityId) {
        String workItemIdParam = RestContext.request.params.get('workItemId');
        Set<Id> workItemIds = resolveWorkItemIds(entityId, workItemIdParam);
        List<ContentDocumentLink> links = [
            SELECT ContentDocument.Title, ContentDocument.FileExtension,
                   ContentDocument.ContentSize, ContentDocument.CreatedDate,
                   ContentDocument.LatestPublishedVersionId, LinkedEntityId
            FROM ContentDocumentLink WHERE LinkedEntityId IN :workItemIds
            WITH SYSTEM_MODE ORDER BY ContentDocument.CreatedDate DESC LIMIT 500
        ];
        List<Map<String, Object>> files = new List<Map<String, Object>>();
        for (ContentDocumentLink cdl : links) {
            files.add(new Map<String, Object>{
                'id' => cdl.ContentDocument.LatestPublishedVersionId,
                'name' => cdl.ContentDocument.Title,
                'extension' => cdl.ContentDocument.FileExtension,
                'size' => cdl.ContentDocument.ContentSize,
                'createdDate' => cdl.ContentDocument.CreatedDate,
                'workItemId' => cdl.LinkedEntityId
            });
        }
        sendSuccess(files);
    }

    private static Set<Id> resolveWorkItemIds(Id entityId, String workItemIdParam) {
        Set<Id> ids = new Set<Id>();
        List<WorkItem__c> items;
        if (String.isNotBlank(workItemIdParam)) {
            items = [SELECT Id FROM WorkItem__c WHERE Id = :workItemIdParam AND ClientNetworkEntityLookup__c = :entityId WITH SYSTEM_MODE];
        } else {
            items = [SELECT Id FROM WorkItem__c WHERE ClientNetworkEntityLookup__c = :entityId WITH SYSTEM_MODE LIMIT 500];
        }
        for (WorkItem__c wi : items) { ids.add(wi.Id); }
        return ids;
    }

    private static void getBoardSummary(Id entityId) {
        // Use the REST-safe variant — draftBoardSummary() throws AuraHandledException
        // on validation failure, which raises an UNCATCHABLE LimitException when
        // called outside an Aura/VF context (this is a REST endpoint).
        try {
            sendSuccess(new Map<String, Object>{ 'summary' => DeliveryAiController.draftBoardSummaryForRest(entityId) });
        } catch (DeliveryHubException e) {
            // Expected: AI not configured, no work items, OpenAI down, etc.
            // Degrade gracefully — the client treats `summary: null` as "no summary available".
            sendSuccess(new Map<String, Object>{ 'summary' => null, 'reason' => e.getMessage() });
        } catch (Exception e) {
            // Unexpected: log + degrade. Don't leak the raw message to the client.
            System.debug(LoggingLevel.WARN, 'getBoardSummary failed: ' + e.getMessage() + '\n' + e.getStackTraceString());
            sendSuccess(new Map<String, Object>{ 'summary' => null });
        }
    }

    // ── POST Routing ───────────────────────────────────────────────────

    private static void routePost(String resource, String jsonBody, Id entityId) {
        if (resource == 'work-items') { postWorkItem(jsonBody, entityId); }
        else if (resource.contains('/comments')) { postComment(resource, jsonBody, entityId); }
        else if (resource == 'approve-worklogs') { approveReject(jsonBody, true, entityId); }
        else if (resource == 'reject-worklogs') { approveReject(jsonBody, false, entityId); }
        else if (resource == 'log-hours') { postLogHours(jsonBody, entityId); }
        else if (resource == 'document-approve') { postDocumentApprove(jsonBody); }
        else if (resource == 'document-dispute') { postDocumentDispute(jsonBody); }
        else if (routePostFeatureCockpit(resource, jsonBody)) { return; }
        else { sendError(404, 'Unknown resource: ' + resource); }
    }

    // ── POST Feature Cockpit Routes (PR 8) ─────────────────────────────

    /**
     * @description Routes the feature-cockpit POST endpoints. Each operates on
     *              org-wide feature catalog state (Feature__c, FeatureToggleRequest__c,
     *              FeatureToggleApproval__c) rather than per-tenant data, so they
     *              don't take the entityId. Authentication still happens via X-Api-Key
     *              in handlePost. Returns true if the path matched.
     * @param resource Path segment after /api/.
     * @param jsonBody The raw request body.
     * @return true if a feature-cockpit route was matched and handled.
     */
    private static Boolean routePostFeatureCockpit(String resource, String jsonBody) {
        if (resource.startsWith('features/') && resource.endsWith('/toggle')) {
            postFeatureToggle(resource, jsonBody);
            return true;
        }
        if (resource.startsWith('feature-toggle-approvals/')) {
            if (resource.endsWith('/grant')) {
                postFeatureApprovalDecision(resource, jsonBody, true);
                return true;
            }
            if (resource.endsWith('/reject')) {
                postFeatureApprovalDecision(resource, jsonBody, false);
                return true;
            }
        }
        return false;
    }

    /**
     * @description POST /features/{name}/toggle — submits a new
     *              FeatureToggleRequest__c. Body shape:
     *                { "action": "Enable" | "Disable", "reason": "..." }
     *              The {name} segment matches Feature__c.Name or
     *              FeatureDefinitionTxt__c (case-insensitive).
     * @param resource Path segment.
     * @param jsonBody Raw request body.
     */
    private static void postFeatureToggle(String resource, String jsonBody) {
        String featureName = resource.substringBetween('features/', '/toggle');
        if (String.isBlank(featureName)) { sendError(400, 'Feature name is required.'); return; }
        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String action = (String) body.get('action');
        String reason = (String) body.get('reason');
        if (action != 'Enable' && action != 'Disable') {
            sendError(400, 'action must be Enable or Disable.'); return;
        }
        Id featureId = resolveFeatureIdByName(featureName);
        if (featureId == null) { sendError(404, 'Feature not found: ' + featureName); return; }

        // Idempotency guard — if a Pending or Granted request for the same
        // (feature, action) already exists, return its id rather than inserting
        // a duplicate row. Closes the duplicate-Pending-on-network-retry hole
        // noted in the 2026-05-21 REST surface review §6.
        List<FeatureToggleRequest__c> existing = [
            SELECT Id FROM FeatureToggleRequest__c
            WHERE FeatureLookup__c = :featureId
              AND ActionPk__c = :action
              AND StatusPk__c IN ('Pending', 'Granted')
            WITH SYSTEM_MODE LIMIT 1
        ];
        if (!existing.isEmpty()) {
            sendSuccess(new Map<String, Object>{
                'requestId' => existing[0].Id,
                'featureId' => featureId,
                'status' => 'Pending'
            });
            return;
        }

        try {
            Id requestId = DeliveryFeatureApprovalService.submit(featureId, action, reason);
            sendSuccess(new Map<String, Object>{
                'requestId' => requestId,
                'featureId' => featureId,
                'status' => 'Pending'
            }, 201);
        } catch (AuraHandledException e) {
            sendError(400, e.getMessage());
        }
    }

    /**
     * @description POST /feature-toggle-approvals/{id}/grant or /reject.
     *              Body shape: { "note": "..." }
     * @param resource Path segment.
     * @param jsonBody Raw request body.
     * @param grant true for grant, false for reject.
     */
    private static void postFeatureApprovalDecision(String resource, String jsonBody, Boolean grant) {
        String suffix = grant ? '/grant' : '/reject';
        String approvalIdStr = resource.substringBetween('feature-toggle-approvals/', suffix);
        if (String.isBlank(approvalIdStr)) { sendError(400, 'Approval Id is required.'); return; }
        Id approvalId;
        try { approvalId = Id.valueOf(approvalIdStr); }
        catch (Exception e) { sendError(400, 'Invalid approval Id.'); return; }
        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String note = (String) body.get('note');
        try {
            if (grant) {
                DeliveryFeatureApprovalService.grant(approvalId, note);
            } else {
                DeliveryFeatureApprovalService.reject(approvalId, note);
            }
            Map<String, Object> resp = describeApprovalAfterDecision(approvalId);
            sendSuccess(resp);
        } catch (AuraHandledException e) {
            sendError(400, e.getMessage());
        }
    }

    private static Map<String, Object> describeApprovalAfterDecision(Id approvalId) {
        List<FeatureToggleApproval__c> rows = [
            SELECT Id, StatusPk__c, RequestLookup__c, RequestLookup__r.StatusPk__c
            FROM FeatureToggleApproval__c
            WHERE Id = :approvalId
            WITH SYSTEM_MODE LIMIT 1
        ];
        Map<String, Object> resp = new Map<String, Object>{
            'approvalId' => approvalId
        };
        if (!rows.isEmpty()) {
            FeatureToggleApproval__c row = rows[0];
            resp.put('status', row.StatusPk__c);
            resp.put('requestId', row.RequestLookup__c);
            if (row.RequestLookup__r != null) {
                resp.put('requestStatus', row.RequestLookup__r.StatusPk__c);
            }
        }
        return resp;
    }

    /**
     * @description GET /feature-toggle-requests — paginated list of
     *              FeatureToggleRequest__c rows. Optional query params:
     *                ?status=Pending|Granted|Applied|Rejected|RolledBack
     *                ?feature=<name>  (matches FeatureLookup__r.Name)
     *                ?pageOffset=N    (LIMIT/OFFSET pagination)
     */
    private static void getFeatureToggleRequests() {
        String statusFilter = RestContext.request.params.get('status');
        String featureFilter = RestContext.request.params.get('feature');
        Integer offset = getPageOffset();
        List<FeatureToggleRequest__c> requests = queryFeatureToggleRequests(
            statusFilter, featureFilter, offset
        );
        List<Map<String, Object>> data = new List<Map<String, Object>>();
        for (FeatureToggleRequest__c req : requests) {
            data.add(buildFeatureRequestMap(req));
        }
        // Pagination envelope — `hasMore` is a heuristic (true when the LIMIT
        // was filled); accurate enough for client UX without a second SOQL.
        // See docs/audits/rest-api-surface-review-2026-05-21.md §8.
        Integer maxRows = FEATURE_TOGGLE_PAGE_SIZE;
        Map<String, Object> resp = new Map<String, Object>{
            'data'     => data,
            'offset'   => offset,
            'pageSize' => maxRows,
            'hasMore'  => data.size() >= maxRows
        };
        sendSuccess(resp);
    }

    private static List<FeatureToggleRequest__c> queryFeatureToggleRequests(
        String statusFilter, String featureFilter, Integer offset
    ) {
        Integer maxRows = FEATURE_TOGGLE_PAGE_SIZE;
        Integer safeOffset = (offset == null || offset < 0) ? 0 : offset;
        if (String.isNotBlank(statusFilter) && String.isNotBlank(featureFilter)) {
            return [
                SELECT Id, ActionPk__c, StatusPk__c, ReasonTxt__c, RequestedDateTime__c,
                       FeatureLookup__c, FeatureLookup__r.Name,
                       FeatureLookup__r.FeatureDefinitionTxt__c
                FROM FeatureToggleRequest__c
                WHERE StatusPk__c = :statusFilter
                  AND FeatureLookup__r.Name = :featureFilter
                WITH SYSTEM_MODE
                ORDER BY RequestedDateTime__c DESC NULLS LAST
                LIMIT :maxRows OFFSET :safeOffset
            ];
        }
        if (String.isNotBlank(statusFilter)) {
            return [
                SELECT Id, ActionPk__c, StatusPk__c, ReasonTxt__c, RequestedDateTime__c,
                       FeatureLookup__c, FeatureLookup__r.Name,
                       FeatureLookup__r.FeatureDefinitionTxt__c
                FROM FeatureToggleRequest__c
                WHERE StatusPk__c = :statusFilter
                WITH SYSTEM_MODE
                ORDER BY RequestedDateTime__c DESC NULLS LAST
                LIMIT :maxRows OFFSET :safeOffset
            ];
        }
        if (String.isNotBlank(featureFilter)) {
            return [
                SELECT Id, ActionPk__c, StatusPk__c, ReasonTxt__c, RequestedDateTime__c,
                       FeatureLookup__c, FeatureLookup__r.Name,
                       FeatureLookup__r.FeatureDefinitionTxt__c
                FROM FeatureToggleRequest__c
                WHERE FeatureLookup__r.Name = :featureFilter
                WITH SYSTEM_MODE
                ORDER BY RequestedDateTime__c DESC NULLS LAST
                LIMIT :maxRows OFFSET :safeOffset
            ];
        }
        return [
            SELECT Id, ActionPk__c, StatusPk__c, ReasonTxt__c, RequestedDateTime__c,
                   FeatureLookup__c, FeatureLookup__r.Name,
                   FeatureLookup__r.FeatureDefinitionTxt__c
            FROM FeatureToggleRequest__c
            WITH SYSTEM_MODE
            ORDER BY RequestedDateTime__c DESC NULLS LAST
            LIMIT :maxRows OFFSET :safeOffset
        ];
    }

    private static Map<String, Object> buildFeatureRequestMap(FeatureToggleRequest__c req) {
        String featureName = null;
        if (req.FeatureLookup__r != null) {
            featureName = String.isNotBlank(req.FeatureLookup__r.FeatureDefinitionTxt__c)
                ? req.FeatureLookup__r.FeatureDefinitionTxt__c
                : req.FeatureLookup__r.Name;
        }
        return new Map<String, Object>{
            'id' => req.Id,
            'featureId' => req.FeatureLookup__c,
            'featureName' => featureName,
            'action' => req.ActionPk__c,
            'status' => req.StatusPk__c,
            'reason' => req.ReasonTxt__c,
            'requestedAt' => req.RequestedDateTime__c
        };
    }

    // ── Watcher Health (entity-scoped) ──────────────────────────────────

    /**
     * @description GET /api/watcher-health — returns the caller entity's slice
     *              of the most recent Watcher digest run: a freshness timestamp,
     *              an overallStatus derived solely from the caller's own flagged
     *              records, and the caller's own flagged work items + documents.
     *              The WatcherDigest__c run is org-wide; this endpoint
     *              deliberately filters the flagged-Id payloads down to records
     *              owned by the authenticated entity, so one tenant never sees
     *              another tenant's flagged items, the org-wide signal totals,
     *              the internal digest body, or the Slack payload.
     * @param entityId The authenticated (or delegated) NetworkEntity__c.Id.
     */
    private static void getWatcherHealth(Id entityId) {
        List<WatcherDigest__c> digests = [
            SELECT RunDateTime__c, FlaggedWorkItemIdsTxt__c, FlaggedDocumentIdsTxt__c
            FROM WatcherDigest__c
            WITH SYSTEM_MODE
            ORDER BY RunDateTime__c DESC NULLS LAST
            LIMIT 1
        ];
        if (digests.isEmpty()) {
            sendSuccess(new Map<String, Object>{
                'lastRunAt' => null,
                'overallStatus' => 'Unknown',
                'flaggedWorkItemCount' => 0,
                'flaggedDocumentCount' => 0,
                'flaggedWorkItems' => new List<Object>(),
                'flaggedDocuments' => new List<Object>()
            });
            return;
        }
        WatcherDigest__c digest = digests.get(0);
        List<Map<String, Object>> flaggedWorkItems = buildEntityFlaggedWorkItems(
            parseCsvIds(digest.FlaggedWorkItemIdsTxt__c), entityId
        );
        List<Map<String, Object>> flaggedDocuments = buildEntityFlaggedDocuments(
            parseCsvIds(digest.FlaggedDocumentIdsTxt__c), entityId
        );
        Boolean clean = flaggedWorkItems.isEmpty() && flaggedDocuments.isEmpty();
        sendSuccess(new Map<String, Object>{
            'lastRunAt' => digest.RunDateTime__c,
            'overallStatus' => clean ? 'Healthy' : 'Attention',
            'flaggedWorkItemCount' => flaggedWorkItems.size(),
            'flaggedDocumentCount' => flaggedDocuments.size(),
            'flaggedWorkItems' => flaggedWorkItems,
            'flaggedDocuments' => flaggedDocuments
        });
    }

    private static List<Map<String, Object>> buildEntityFlaggedWorkItems(Set<Id> ids, Id entityId) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        if (ids.isEmpty()) { return out; }
        for (WorkItem__c wi : [
            SELECT Id, Name, BriefDescriptionTxt__c, StatusPk__c, StageNamePk__c, SLATargetDate__c
            FROM WorkItem__c
            WHERE Id IN :ids AND ClientNetworkEntityLookup__c = :entityId
            WITH SYSTEM_MODE
            ORDER BY SLATargetDate__c ASC NULLS LAST
            LIMIT 200
        ]) {
            out.add(new Map<String, Object>{
                'id' => wi.Id,
                'name' => wi.Name,
                'title' => wi.BriefDescriptionTxt__c,
                'status' => wi.StatusPk__c,
                'stage' => wi.StageNamePk__c,
                'slaTargetDate' => wi.SLATargetDate__c
            });
        }
        return out;
    }

    private static List<Map<String, Object>> buildEntityFlaggedDocuments(Set<Id> ids, Id entityId) {
        List<Map<String, Object>> out = new List<Map<String, Object>>();
        if (ids.isEmpty()) { return out; }
        for (DeliveryDocument__c doc : [
            SELECT Id, Name, StatusPk__c, TemplatePk__c, DueDateDate__c
            FROM DeliveryDocument__c
            WHERE Id IN :ids AND NetworkEntityId__c = :entityId
            WITH SYSTEM_MODE
            ORDER BY DueDateDate__c ASC NULLS LAST
            LIMIT 200
        ]) {
            out.add(new Map<String, Object>{
                'id' => doc.Id,
                'name' => doc.Name,
                'status' => doc.StatusPk__c,
                'template' => doc.TemplatePk__c,
                'dueDate' => doc.DueDateDate__c
            });
        }
        return out;
    }

    /**
     * @description Parses a comma-separated Id payload (WatcherDigest__c stores
     *              its flagged record Ids this way) into a Set&lt;Id&gt;,
     *              silently skipping blanks and malformed tokens.
     * @param csv Comma-separated Id string, possibly null / blank.
     * @return Set of valid Ids (never null).
     */
    private static Set<Id> parseCsvIds(String csv) {
        Set<Id> ids = new Set<Id>();
        if (String.isBlank(csv)) { return ids; }
        for (String token : csv.split(',')) {
            String trimmed = (token == null) ? '' : token.trim();
            if (String.isBlank(trimmed)) { continue; }
            try {
                ids.add(Id.valueOf(trimmed));
            } catch (Exception e) {
                System.debug(LoggingLevel.WARN,
                    '[DeliveryPublicApiService.parseCsvIds] skipping malformed Id token "' + trimmed + '": ' + e.getMessage());
            }
        }
        return ids;
    }

    // ── Onboarding Progress (subject-scoped via X-Portal-User) ──────────

    /**
     * @description GET /api/onboarding-progress — returns onboarding-track
     *              progress for the user identified by the X-Portal-User header.
     *              Realises the REST exposure DeliveryOnboardingService was
     *              built for ("external onboarding portal drives the same flow").
     *              Optional ?track=&lt;DeveloperName&gt; filters to one track.
     *              Quiz score / attempts are intentionally omitted (PII
     *              minimisation) — only completion state + timestamps + a
     *              completed-lesson count are returned. The header email is
     *              resolved to an active User; an unmatched email yields an
     *              empty list (200), so a portal whose users aren't yet
     *              provisioned as Salesforce Users degrades cleanly.
     */
    private static void getOnboardingProgress() {
        String email = getPortalEmail();
        if (String.isBlank(email)) {
            sendError(400, 'X-Portal-User header is required.');
            return;
        }
        Id subjectUserId = resolveUserIdByEmail(email);
        if (subjectUserId == null) {
            sendSuccess(new List<Object>());
            return;
        }
        String trackFilter = RestContext.request.params.get('track');
        List<Map<String, Object>> data = new List<Map<String, Object>>();
        for (OnboardingProgress__c row : queryOnboardingProgress(subjectUserId, trackFilter)) {
            data.add(buildOnboardingProgressMap(row));
        }
        sendSuccess(data);
    }

    private static Id resolveUserIdByEmail(String email) {
        List<User> users = [
            SELECT Id FROM User
            WHERE IsActive = true AND (Username = :email OR Email = :email)
            WITH SYSTEM_MODE
            ORDER BY Username ASC
            LIMIT 1
        ];
        return users.isEmpty() ? null : users.get(0).Id;
    }

    private static List<OnboardingProgress__c> queryOnboardingProgress(Id subjectUserId, String trackFilter) {
        if (String.isNotBlank(trackFilter)) {
            return [
                SELECT TrackTxt__c, StartedDateTime__c, CompletedDateTime__c,
                       WalkthroughScheduledDateTime__c, WalkthroughCompletedDateTime__c,
                       LessonsCompletedJsonTxt__c
                FROM OnboardingProgress__c
                WHERE UserLookup__c = :subjectUserId AND TrackTxt__c = :trackFilter
                WITH SYSTEM_MODE
                ORDER BY CreatedDate DESC
                LIMIT 100
            ];
        }
        return [
            SELECT TrackTxt__c, StartedDateTime__c, CompletedDateTime__c,
                   WalkthroughScheduledDateTime__c, WalkthroughCompletedDateTime__c,
                   LessonsCompletedJsonTxt__c
            FROM OnboardingProgress__c
            WHERE UserLookup__c = :subjectUserId
            WITH SYSTEM_MODE
            ORDER BY CreatedDate DESC
            LIMIT 100
        ];
    }

    private static Map<String, Object> buildOnboardingProgressMap(OnboardingProgress__c row) {
        return new Map<String, Object>{
            'track' => row.TrackTxt__c,
            'startedAt' => row.StartedDateTime__c,
            'completedAt' => row.CompletedDateTime__c,
            'isComplete' => row.CompletedDateTime__c != null,
            'walkthroughScheduledAt' => row.WalkthroughScheduledDateTime__c,
            'walkthroughCompletedAt' => row.WalkthroughCompletedDateTime__c,
            'lessonsCompletedCount' => countLessonsCompleted(row.LessonsCompletedJsonTxt__c)
        };
    }

    /**
     * @description Counts entries in LessonsCompletedJsonTxt__c (a JSON array of
     *              {lesson, completedAt} objects). Tolerates null / malformed
     *              JSON by returning 0.
     * @param raw Raw JSON string from the progress row.
     * @return Count of completed lessons.
     */
    private static Integer countLessonsCompleted(String raw) {
        if (String.isBlank(raw)) { return 0; }
        try {
            Object parsed = JSON.deserializeUntyped(raw);
            if (parsed instanceof List<Object>) {
                return ((List<Object>) parsed).size();
            }
        } catch (Exception ignore) {
            return 0;
        }
        return 0;
    }

    /**
     * @description Looks up a Feature__c by Name OR FeatureDefinitionTxt__c
     *              (case-insensitive). Returns null if no match.
     * @param featureName The {name} path segment.
     * @return Matching Feature__c.Id, or null.
     */
    private static Id resolveFeatureIdByName(String featureName) {
        if (String.isBlank(featureName)) { return null; }
        List<Feature__c> rows = [
            SELECT Id FROM Feature__c
            WHERE Name = :featureName OR FeatureDefinitionTxt__c = :featureName
            WITH SYSTEM_MODE
            LIMIT 1
        ];
        return rows.isEmpty() ? null : rows[0].Id;
    }

    private static void postWorkItem(String jsonBody, Id entityId) {
        Map<String, Object> bodyMap = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String title = (String) bodyMap.get('title');
        String description = (String) bodyMap.get('description');

        // v0.200 defense-in-depth: reject blank-payload creates at the API edge.
        // Background: the cloudnimbus Slack approval handler at one point
        // POSTed empty suggestedWorkRequest objects and dh-prod accepted them,
        // creating 40 blank WorkItem rows. The downstream submitPortalRequest
        // checks title alone — this check mirrors its contract but surfaces
        // a clean HTTP 400 (rather than AuraHandledException 400) and makes
        // the rule explicit at the REST boundary.
        if (String.isBlank(title) && String.isBlank(description)) {
            sendError(400,
                'Work item must include at least a title or description. '
                + 'Blank payloads are rejected at the ingestor to prevent '
                + 'automation from creating empty records.');
            return;
        }

        Map<String, String> data = new Map<String, String>();
        data.put('title', title);
        data.put('description', description);
        data.put('priority', (String) bodyMap.get('priority'));
        data.put('type', (String) bodyMap.get('type'));
        data.put('networkEntityId', entityId);
        Id newId = DeliveryPortalController.submitPortalRequest(data);
        sendSuccess(new Map<String, Object>{ 'id' => newId, 'status' => 'Created' }, 201);
    }

    private static void postComment(String resource, String jsonBody, Id entityId) {
        String workItemId = resource.substringBetween('work-items/', '/comments');
        if (String.isBlank(workItemId)) { sendError(400, 'Work item ID required.'); return; }
        try {
            DeliveryPortalController.getPortalWorkItemDetail(workItemId, entityId);
        } catch (Exception e) {
            sendError(403, 'Access denied.'); return;
        }
        Map<String, Object> bodyMap = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        Id commentId = DeliveryPortalController.addPortalComment(workItemId, (String) bodyMap.get('body'));
        sendSuccess(new Map<String, Object>{ 'id' => commentId, 'status' => 'Created' }, 201);
    }

    private static void approveReject(String jsonBody, Boolean approve, Id entityId) {
        Map<String, Object> bodyMap = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        List<Object> rawIds = (List<Object>) bodyMap.get('workLogIds');
        List<Id> ids = new List<Id>();
        if (rawIds != null) { for (Object r : rawIds) { ids.add(Id.valueOf((String) r)); } }
        // All or nothing: a list with someone else's hours in it changes nothing.
        Integer theirs = [
            SELECT COUNT() FROM WorkLog__c
            WHERE Id IN :ids AND WorkItemLookup__r.ClientNetworkEntityLookup__c = :entityId WITH SYSTEM_MODE
        ];
        if (theirs != new Set<Id>(ids).size()) {
            sendError(403, 'Some of these hours belong to someone else. Nothing was changed.');
            return;
        }
        // API-key authenticated caller running as the site user: use the
        // unguarded core (the approver/admin role check is for LWC callers).
        DeliveryTimeLoggerController.decideWorkLogs(ids, approve);
        sendSuccess(new Map<String, Object>{ 'status' => approve ? 'Approved' : 'Rejected', 'count' => ids.size() });
    }

    private static void postLogHours(String jsonBody, Id entityId) {
        Map<String, Object> b = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String workItemId = (String) b.get('workItemId');
        Decimal hours = b.get('hours') != null ? (Decimal) b.get('hours') : null;
        if (String.isBlank(workItemId) || hours == null || hours <= 0) {
            sendError(400, 'workItemId and positive hours required.'); return;
        }
        List<WorkItem__c> items = [
            SELECT Id, Name, BriefDescriptionTxt__c FROM WorkItem__c
            WHERE Id = :workItemId AND ClientNetworkEntityLookup__c = :entityId
            WITH SYSTEM_MODE LIMIT 1
        ];
        if (items.isEmpty()) { sendError(403, 'Work item not found or access denied.'); return; }
        String dateStr = (String) b.get('workDate');
        Date workDate = String.isNotBlank(dateStr) ? Date.valueOf(dateStr) : null;
        String description = (String) b.get('workNotes');
        DeliveryTimeLoggerController.logHours(Id.valueOf(workItemId), hours, description, workDate);
        logPortalActivity(items[0], hours, description);
        sendSuccess(new Map<String, Object>{ 'status' => 'Logged', 'hours' => hours }, 201);
    }

    private static void logPortalActivity(WorkItem__c item, Decimal hours, String description) {
        try {
            String portalUser = getPortalEmail();
            ActivityLog__c log = new ActivityLog__c();
            log.ActionTypePk__c = 'Portal_Hours_Logged';
            log.RecordIdTxt__c = item.Id;
            log.ComponentNameTxt__c = 'PortalTimeEntry';
            log.ContextDataTxt__c = JSON.serialize(new Map<String, Object>{
                'workItemId' => item.Id, 'workItemName' => item.Name,
                'hours' => hours, 'portalUser' => portalUser,
                'description' => description
            });
            log.UserIdTxt__c = UserInfo.getUserId();
            Database.insert(log, AccessLevel.SYSTEM_MODE);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'Portal activity log failed: ' + e.getMessage());
        }
    }

    private static void postDocumentApprove(String jsonBody) {
        Map<String, Object> bodyMap = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String token = (String) bodyMap.get('token');
        if (String.isBlank(token)) { sendError(400, 'token is required.'); return; }
        sendSuccess(DeliveryDocumentController.approveDocumentByToken(token));
    }

    private static void postDocumentDispute(String jsonBody) {
        Map<String, Object> bodyMap = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String token = (String) bodyMap.get('token');
        String reason = (String) bodyMap.get('reason');
        if (String.isBlank(token)) { sendError(400, 'token is required.'); return; }
        sendSuccess(DeliveryDocumentController.disputeDocumentByToken(token, reason));
    }

    // ── Dev-Loop Mirror (PR 9 / Layer 6) ───────────────────────────────

    /**
     * @description POST /deliveryhub/v1/api/scratch-orgs — invoked by GH
     *              Actions after CumulusCI provisions a scratch. Body:
     *              {branch, orgId, loginUrl, cciFlow, workItemName (opt),
     *              expiresAt (opt ISO-8601), autoCreateWorkItem (opt bool)}.
     *              Resolves the WI by Name when provided; otherwise leaves
     *              WorkItemLookup__c null UNLESS autoCreateWorkItem=true, in
     *              which case a stub WorkItem__c is auto-inserted so the
     *              scratch row is visible in the deliveryDevLoopGuide LWC
     *              (which filters by linked WI). Closes the Flow 6 #2 gap
     *              from docs/audits/e2e-walkthrough-2026-05-21.md. Returns
     *              {id, state:&apos;Active&apos;, workItemId, workItemAutoCreated}.
     * @param jsonBody Raw request body.
     */
    private static void postScratchOrg(String jsonBody) {
        Map<String, Object> bodyMap = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String orgId = (String) bodyMap.get('orgId');
        if (String.isBlank(orgId)) { sendError(400, 'orgId is required.'); return; }
        ScratchOrgInstance__c soi = new ScratchOrgInstance__c();
        soi.OrgIdTxt__c = orgId;
        soi.Name = orgId; // Name is required (auto-name not configured); use orgId as a sane default.
        String branchName = (String) bodyMap.get('branch');
        soi.BranchTxt__c = branchName;
        soi.LoginUrl__c = (String) bodyMap.get('loginUrl');
        soi.CciFlowTxt__c = (String) bodyMap.get('cciFlow');
        soi.StatePk__c = 'Active';
        soi.LastSyncDateTime__c = Datetime.now();
        String expiresAt = (String) bodyMap.get('expiresAt');
        if (String.isNotBlank(expiresAt)) {
            try {
                soi.ExpiresDateTime__c = (DateTime) JSON.deserialize('"' + expiresAt + '"', DateTime.class);
            } catch (Exception e) {
                System.debug(LoggingLevel.WARN,
                    '[DeliveryPublicApiService.POST /scratch-orgs] Bad expiresAt timestamp "'
                    + expiresAt + '" — falling back to null. ' + e.getMessage());
            }
        }
        String workItemName = (String) bodyMap.get('workItemName');
        Boolean workItemAutoCreated = false;
        if (String.isNotBlank(workItemName)) {
            List<WorkItem__c> matches = [
                SELECT Id FROM WorkItem__c WHERE Name = :workItemName
                WITH SYSTEM_MODE LIMIT 1
            ];
            if (!matches.isEmpty()) {
                soi.WorkItemLookup__c = matches.get(0).Id;
            } else {
                // Flow 6 #2 gap closure — auto-create a stub WI gated behind
                // the opt-in flag so existing callers don't change behavior.
                Object autoFlag = bodyMap.get('autoCreateWorkItem');
                Boolean shouldAutoCreate = (autoFlag instanceof Boolean) && ((Boolean) autoFlag);
                if (shouldAutoCreate) {
                    Id stubId = createStubWorkItemForBranch(workItemName, branchName);
                    if (stubId != null) {
                        soi.WorkItemLookup__c = stubId;
                        workItemAutoCreated = true;
                    }
                }
            }
        }
        Database.SaveResult sr = Database.insert(soi, false, AccessLevel.SYSTEM_MODE);
        if (!sr.isSuccess()) {
            sendError(500, 'Insert failed: ' + sr.getErrors().get(0).getMessage());
            return;
        }
        sendSuccess(new Map<String, Object>{
            'id' => sr.getId(),
            'state' => 'Active',
            'workItemId' => soi.WorkItemLookup__c,
            'workItemAutoCreated' => workItemAutoCreated
        }, 201);
    }

    /**
     * @description Inserts a stub WorkItem__c so a scratch org POSTed against
     *              an unknown workItemName still surfaces in the dev-loop LWC
     *              (which filters by linked WI). The stub ships as
     *              StatusPk__c='New' (legitimate intake state — do NOT
     *              normalize to Active) and StageNamePk__c='Backlog' so it
     *              shows up on the board for grooming. The original
     *              workItemName + branch are stored in BriefDescriptionTxt__c
     *              (Name is AutoNumber so we cannot reuse the provided name).
     *              Caller (UserInfo.getUserId()) is set as DeveloperLookup__c.
     * @param requestedName  The workItemName from the POST body (preserved
     *                       in description for human discoverability).
     * @param branchName     Optional branch name from the POST body.
     * @return Id of the newly-inserted WorkItem__c, or null if the insert
     *         failed (failure is non-fatal — the scratch row is still
     *         created, just unlinked).
     */
    private static Id createStubWorkItemForBranch(String requestedName, String branchName) {
        String branchDescriptor = String.isNotBlank(branchName) ? branchName : requestedName;
        String briefDescription = 'Auto-created from /scratch-orgs POST for branch ' + branchDescriptor;
        // BriefDescriptionTxt__c is Text(100) — truncate defensively.
        if (briefDescription.length() > 100) {
            briefDescription = briefDescription.substring(0, 100);
        }
        WorkItem__c stub = new WorkItem__c();
        stub.BriefDescriptionTxt__c = briefDescription;
        stub.StatusPk__c = 'New';                  // intake state per [[status-new-is-intake-state]]
        stub.StageNamePk__c = 'Backlog';           // surfaces on the Kanban for grooming
        stub.SortOrderNumber__c = 9999;            // sortable but at the bottom
        stub.DeveloperLookup__c = UserInfo.getUserId();
        if (String.isNotBlank(branchName)) {
            stub.BranchTxt__c = branchName.length() > 255 ? branchName.substring(0, 255) : branchName;
        }
        Database.SaveResult sr = Database.insert(stub, false, AccessLevel.SYSTEM_MODE);
        if (!sr.isSuccess()) {
            System.debug(LoggingLevel.WARN,
                '[DeliveryPublicApiService.createStubWorkItemForBranch] '
                + 'Stub WI insert failed for branch "' + branchDescriptor + '": '
                + sr.getErrors().get(0).getMessage());
            return null;
        }
        return sr.getId();
    }

    /**
     * @description PATCH /deliveryhub/v1/api/scratch-orgs/{id} — invoked by
     *              GH Actions during teardown / state transitions. Body:
     *              {state, lastSyncAt (opt)}. State must be one of the
     *              ScratchOrgState GVS values; anything else returns 400.
     * @param resource Full resource path including the id segment.
     * @param jsonBody Raw request body.
     */
    private static void patchScratchOrg(String resource, String jsonBody) {
        String soiId = resource.substringAfter('scratch-orgs/');
        if (String.isBlank(soiId)) { sendError(400, 'Scratch org id is required.'); return; }
        Map<String, Object> bodyMap = (Map<String, Object>) JSON.deserializeUntyped(jsonBody);
        String state = (String) bodyMap.get('state');
        if (String.isBlank(state)) { sendError(400, 'state is required.'); return; }
        List<ScratchOrgInstance__c> existing = [
            SELECT Id FROM ScratchOrgInstance__c WHERE Id = :soiId
            WITH SYSTEM_MODE LIMIT 1
        ];
        if (existing.isEmpty()) { sendError(404, 'Scratch org not found.'); return; }
        ScratchOrgInstance__c row = existing.get(0);
        row.StatePk__c = state;
        String lastSyncAt = (String) bodyMap.get('lastSyncAt');
        if (String.isNotBlank(lastSyncAt)) {
            try { row.LastSyncDateTime__c = (DateTime) JSON.deserialize('"' + lastSyncAt + '"', DateTime.class); }
            catch (Exception e) { row.LastSyncDateTime__c = Datetime.now(); }
        } else {
            row.LastSyncDateTime__c = Datetime.now();
        }
        Database.SaveResult sr = Database.update(row, false, AccessLevel.SYSTEM_MODE);
        if (!sr.isSuccess()) {
            sendError(400, 'Update failed: ' + sr.getErrors().get(0).getMessage());
            return;
        }
        sendSuccess(new Map<String, Object>{
            'id' => row.Id,
            'state' => row.StatePk__c
        });
    }

    // ── Auth + Resolution ──────────────────────────────────────────────

    /**
     * @description Applies the public-API rate-limit gate (opt-in via the
     *              `PublicApiRateLimitNumber__c` org-default setting). Returns
     *              true when the request should proceed and false when the
     *              caller has been rate-limited (response already populated
     *              with 429 + Retry-After). Shared across handleGet,
     *              handlePost, and handlePatch — closes the PATCH gap noted
     *              in the 2026-05-21 REST surface review.
     * @param entityId The authenticated NetworkEntity__c.Id used as the rate-
     *                 limit bucket key.
     * @return true if the request may proceed, false if 429 was returned.
     */
    private static Boolean enforceRateLimit(Id entityId) {
        DeliveryHubSettings__c rlSettings = DeliveryHubSettings__c.getOrgDefaults();
        if (rlSettings == null || rlSettings.PublicApiRateLimitNumber__c == null) {
            return true;
        }
        Integer publicApiLimit = (Integer) rlSettings.PublicApiRateLimitNumber__c;
        if (DeliveryRateLimitService.isRateLimited(entityId, 'PublicAPI', publicApiLimit, 1)) {
            RestContext.response.statusCode = 429;
            RestContext.response.addHeader('Retry-After', '3600');
            RestContext.response.responseBody = Blob.valueOf('{"error":"Rate limit exceeded"}');
            return false;
        }
        DeliveryRateLimitService.recordRequest(entityId, 'PublicAPI');
        return true;
    }

    private static NetworkEntity__c authenticateRequest() {
        String apiKey = header('X-Api-Key');
        if (String.isBlank(apiKey)) { sendError(401, 'Missing X-Api-Key header.'); return null; }
        List<NetworkEntity__c> entities = [
            SELECT Id, Name, EntityTypePk__c, ConnectionStatusPk__c
            FROM NetworkEntity__c WHERE ApiKeyTxt__c = :apiKey AND ConnectionStatusPk__c = 'Connected'
            WITH SYSTEM_MODE LIMIT 1
        ];
        if (entities.isEmpty()) { sendError(401, 'Invalid API key or entity not connected.'); return null; }
        return entities[0];
    }

    // An email is a name, not proof. With the rule on, the caller must also hold that person's access code.
    private static Boolean isPortalUserProven() {
        String email = getPortalEmail();
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        if (String.isBlank(email) || settings == null || settings.RequirePortalCodeDateTime__c == null
            || DeliveryPortalAccessService.isCodeFor(email, header('X-Portal-Token'))) {
            return true;
        }
        sendError(403, 'X-Portal-User needs that person\'s access code in X-Portal-Token.');
        return false;
    }

    private static Id resolveEffectiveEntity(Id authenticatedEntityId) {
        String portalEmail = getPortalEmail();
        String entityIdParam = RestContext.request.params.get('entityId');
        if (String.isNotBlank(portalEmail) && String.isNotBlank(entityIdParam)) {
            Id requestedId;
            try { requestedId = Id.valueOf(entityIdParam); }
            catch (Exception e) { sendError(400, 'Invalid entityId.'); return null; }
            if (!DeliveryPortalAccessService.validateAccess(portalEmail, requestedId)) {
                sendError(403, 'Portal user does not have access.'); return null;
            }
            return requestedId;
        }
        return authenticatedEntityId;
    }

    // ── Helpers ─────────────────────────────────────────────────────────

    // Some callers send header names in small letters, and this map minds the difference.
    private static String header(String name) {
        for (String sent : RestContext.request.headers.keySet()) {
            if (name.equalsIgnoreCase(sent)) {
                return RestContext.request.headers.get(sent);
            }
        }
        return null;
    }

    private static String getPortalEmail() {
        return header('X-Portal-User');
    }

    private static Integer getPageOffset() {
        String p = RestContext.request.params.get('pageOffset');
        if (String.isNotBlank(p)) { try { return Integer.valueOf(p); } catch (Exception e) { return 0; } }
        return 0;
    }

    private static String extractResource(String uri) {
        String marker = '/api/';
        Integer idx = uri.indexOf(marker);
        return idx == -1 ? '' : uri.substring(idx + marker.length());
    }

    private static void sendSuccess(Object data) { sendSuccess(data, 200); }

    private static void sendSuccess(Object data, Integer code) {
        RestContext.response.statusCode = code;
        RestContext.response.addHeader('Content-Type', 'application/json');
        RestContext.response.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{ 'success' => true, 'data' => data }));
    }

    private static void sendError(Integer code, String message) {
        RestContext.response.statusCode = code;
        RestContext.response.addHeader('Content-Type', 'application/json');
        RestContext.response.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{ 'success' => false, 'error' => message }));
    }

    /**
     * @description Generates a cryptographically random API key.
     * @return 64-character hex string
     */
    public static String generateApiKey() {
        return EncodingUtil.convertToHex(Crypto.generateAesKey(256));
    }
}
