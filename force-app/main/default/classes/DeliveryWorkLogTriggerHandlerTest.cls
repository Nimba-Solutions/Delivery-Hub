/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Tests for DeliveryWorkLogTriggerHandler.
 * @author Cloud Nimbus LLC
 */
@IsTest
private class DeliveryWorkLogTriggerHandlerTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    @TestSetup
    static void setup() {
        NetworkEntity__c client = new NetworkEntity__c(
            Name = 'Test Client', EntityTypePk__c = 'Client', StatusPk__c = 'Active',
            IntegrationEndpointUrlTxt__c = 'https://test-client.example.com'
        );
        NetworkEntity__c vendor = new NetworkEntity__c(
            Name = 'Test Vendor', EntityTypePk__c = 'Vendor', StatusPk__c = 'Active'
        );
        insert new List<NetworkEntity__c>{ client, vendor };

        WorkItem__c linkedWorkItem = new WorkItem__c(
            BriefDescriptionTxt__c   = 'Client Work Item',
            StageNamePk__c           = 'In Development',
            ClientNetworkEntityLookup__c = client.Id
        );
        WorkItem__c unlinkedWorkItem = new WorkItem__c(
            BriefDescriptionTxt__c = 'No Client Work Item',
            StageNamePk__c         = 'In Development'
        );
        insert new List<WorkItem__c>{ linkedWorkItem, unlinkedWorkItem };

        // Every WorkLog__c is Master-Detail to WorkRequest__c — create one per work item
        insert new List<WorkRequest__c>{
            new WorkRequest__c(
                WorkItemId__c           = linkedWorkItem.Id,
                DeliveryEntityLookup__c   = vendor.Id,
                QuotedHoursNumber__c  = 20,
                HourlyRateCurrency__c = 100,
                StatusPk__c           = 'Accepted'
            ),
            new WorkRequest__c(
                WorkItemId__c           = unlinkedWorkItem.Id,
                DeliveryEntityLookup__c   = vendor.Id,
                QuotedHoursNumber__c  = 10,
                HourlyRateCurrency__c = 100,
                StatusPk__c           = 'Accepted'
            )
        };
    }

    @IsTest
    static void testWorkLogOnClientWorkItemCreatesSyncItem() {
        System.runAs(testUser) {
            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c            = workItem.Id,
                HoursLoggedNumber__c   = 3.5,
                WorkDateDate__c        = Date.today(),
                WorkDescriptionTxt__c  = 'Implemented feature X'
            );
            Test.stopTest();

            List<SyncItem__c> items = [
                SELECT ObjectTypePk__c, DirectionPk__c, StatusPk__c, WorkItemLookup__c
                FROM SyncItem__c
                WHERE WorkItemLookup__c = :workItem.Id
                AND ObjectTypePk__c = 'WorkLog__c'
            ];
            System.assertEquals(1, items.size(), 'Should create 1 sync item for client-linked work item');
            System.assertEquals('WorkLog__c', items[0].ObjectTypePk__c);
            System.assertEquals('Outbound', items[0].DirectionPk__c);
            System.assertEquals('Queued', items[0].StatusPk__c);
        }
    }

    @IsTest
    static void testWorkLogOnUnlinkedWorkItemNoSyncItem() {
        System.runAs(testUser) {
            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'No Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c            = workItem.Id,
                HoursLoggedNumber__c   = 2.0,
                WorkDateDate__c        = Date.today(),
                WorkDescriptionTxt__c  = 'Internal work only'
            );
            Test.stopTest();

            List<SyncItem__c> items = [SELECT Id FROM SyncItem__c WHERE WorkItemLookup__c = :workItem.Id AND ObjectTypePk__c = 'WorkLog__c'];
            System.assertEquals(0, items.size(), 'Should not create sync items for work items without a client');
        }
    }

    @IsTest
    static void testTriggerControlDisabled() {
        System.runAs(testUser) {
            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            DeliveryTriggerControl.disableAfterLogic();

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c            = workItem.Id,
                HoursLoggedNumber__c   = 1.0,
                WorkDateDate__c        = Date.today(),
                WorkDescriptionTxt__c  = 'Trigger disabled test'
            );
            Test.stopTest();

            DeliveryTriggerControl.enableAfterLogic();

            List<SyncItem__c> items = [SELECT Id FROM SyncItem__c WHERE WorkItemLookup__c = :workItem.Id AND ObjectTypePk__c = 'WorkLog__c'];
            System.assertEquals(0, items.size(), 'Should not create sync items when trigger control is disabled');
        }
    }

    // ── Approval gate tests ────────────────────────────────────────────

    @IsTest
    static void testApprovalGateBlocksDraftSync() {
        System.runAs(testUser) {
            // Enable approval
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            settings.RequireWorkLogApprovalDateTime__c = Datetime.now();
            upsert settings;

            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c            = workItem.Id,
                HoursLoggedNumber__c   = 2.0,
                WorkDateDate__c        = Date.today(),
                WorkDescriptionTxt__c  = 'Draft log test',
                StatusPk__c            = 'Draft'
            );
            Test.stopTest();

            List<SyncItem__c> items = [SELECT Id FROM SyncItem__c WHERE WorkItemLookup__c = :workItem.Id AND ObjectTypePk__c = 'WorkLog__c'];
            System.assertEquals(0, items.size(), 'Draft WorkLog should NOT create SyncItem when approval is required');
        }
    }

    @IsTest
    static void testApprovalOnUpdateCreatesSyncItem() {
        System.runAs(testUser) {
            // Enable approval
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            settings.RequireWorkLogApprovalDateTime__c = Datetime.now();
            upsert settings;

            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            // Insert as Draft — no SyncItem expected
            WorkLog__c draftLog = new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c            = workItem.Id,
                HoursLoggedNumber__c   = 4.0,
                WorkDateDate__c        = Date.today(),
                WorkDescriptionTxt__c  = 'Approval update test',
                StatusPk__c            = 'Draft'
            );
            insert draftLog;

            List<SyncItem__c> beforeItems = [SELECT Id FROM SyncItem__c WHERE WorkItemLookup__c = :workItem.Id AND ObjectTypePk__c = 'WorkLog__c'];
            System.assertEquals(0, beforeItems.size(), 'No SyncItem before approval');

            Test.startTest();
            draftLog.StatusPk__c = 'Approved';
            update draftLog;
            Test.stopTest();

            List<SyncItem__c> afterItems = [
                SELECT ObjectTypePk__c, DirectionPk__c, StatusPk__c
                FROM SyncItem__c
                WHERE WorkItemLookup__c = :workItem.Id
                AND ObjectTypePk__c = 'WorkLog__c'
            ];
            System.assertEquals(1, afterItems.size(), 'Approving a Draft log should create SyncItem');
            System.assertEquals('Outbound', afterItems[0].DirectionPk__c);
            System.assertEquals('Queued', afterItems[0].StatusPk__c);
        }
    }

    @IsTest
    static void testNoApprovalSettingSyncsImmediately() {
        System.runAs(testUser) {
            // Explicitly ensure setting is NOT set (default behavior)
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            settings.RequireWorkLogApprovalDateTime__c = null;
            upsert settings;

            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c            = workItem.Id,
                HoursLoggedNumber__c   = 1.5,
                WorkDateDate__c        = Date.today(),
                WorkDescriptionTxt__c  = 'No approval setting test'
            );
            Test.stopTest();

            List<SyncItem__c> items = [SELECT Id FROM SyncItem__c WHERE WorkItemLookup__c = :workItem.Id AND ObjectTypePk__c = 'WorkLog__c'];
            System.assertEquals(1, items.size(), 'Without approval setting, WorkLog should sync immediately');
        }
    }

    @IsTest
    static void testOrphanWorkLogBlocked() {
        System.runAs(testUser) {
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c LIMIT 1];

            Test.startTest();
            try {
                insert new WorkLog__c(
                    RequestId__c           = request.Id,
                    WorkItemLookup__c            = null,
                    HoursLoggedNumber__c   = 2.0,
                    WorkDateDate__c        = Date.today(),
                    WorkDescriptionTxt__c  = 'Orphan log should fail'
                );
                System.assert(false, 'Should have thrown DmlException for missing WorkItemId');
            } catch (DmlException e) {
                System.assert(e.getMessage().contains('Work Item is required'),
                    'Error should mention Work Item requirement: ' + e.getMessage());
            }
            Test.stopTest();
        }
    }

    @IsTest
    static void testWorkDateDefaultsToTodayWhenNull() {
        // Bug 2 regression guard: System Pulse "Hours This Month" filters on
        // WorkDateDate__c, so a null value silently dropped logs from totals.
        // The trigger now defaults the field to today on insert when missing.
        System.runAs(testUser) {
            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            Test.startTest();
            WorkLog__c log = new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c      = workItem.Id,
                HoursLoggedNumber__c   = 2.0,
                WorkDescriptionTxt__c  = 'No work date supplied'
                // WorkDateDate__c intentionally omitted
            );
            insert log;
            Test.stopTest();

            WorkLog__c reloaded = [SELECT WorkDateDate__c FROM WorkLog__c WHERE Id = :log.Id];
            System.assertEquals(Date.today(), reloaded.WorkDateDate__c,
                'Trigger should default WorkDateDate__c to today when null on insert');
        }
    }

    @IsTest
    static void testWorkDateExplicitValuePreserved() {
        // Confirms the default does not stomp explicit user-supplied dates.
        System.runAs(testUser) {
            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            Date backdated = Date.today().addDays(-3);

            Test.startTest();
            WorkLog__c log = new WorkLog__c(
                RequestId__c           = request.Id,
                WorkItemLookup__c      = workItem.Id,
                HoursLoggedNumber__c   = 1.5,
                WorkDateDate__c        = backdated,
                WorkDescriptionTxt__c  = 'Backdated entry'
            );
            insert log;
            Test.stopTest();

            WorkLog__c reloaded = [SELECT WorkDateDate__c FROM WorkLog__c WHERE Id = :log.Id];
            System.assertEquals(backdated, reloaded.WorkDateDate__c,
                'Trigger must preserve explicitly supplied WorkDateDate__c values');
        }
    }

    // ── Parent-scope alignment tests (align-worklog-parent-sync-scope) ─

    @IsTest
    static void testWorkLogOnDisconnectedParentDoesNotPushOutbound() {
        // T-0129 regression: parent WorkItem tagged to a NetworkEntity that
        // looks connected (has an integration endpoint) but whose EntityTypePk__c
        // is NOT 'Client' or 'Both' — so DeliverySyncEngine.captureChanges would
        // NOT push the parent upstream. Before this fix, the WorkLog trigger
        // used a more permissive filter (endpoint-only, no EntityType check) and
        // pushed WorkLogs that landed on the downstream org with no resolvable
        // parent — the 8.5h phantom ledger problem.
        System.runAs(testUser) {
            NetworkEntity__c vendorTypedClient = new NetworkEntity__c(
                Name = 'Acme Corp Prod (T-0001)',
                EntityTypePk__c = 'Vendor', // NOT Client/Both → parent WorkItem would not push upstream
                StatusPk__c = 'Active',
                IntegrationEndpointUrlTxt__c = 'https://client-prod.example.com'
            );
            insert vendorTypedClient;

            WorkItem__c disconnectedWorkItem = new WorkItem__c(
                BriefDescriptionTxt__c = 'Disconnected Parent',
                StageNamePk__c = 'In Development',
                ClientNetworkEntityLookup__c = vendorTypedClient.Id
            );
            insert disconnectedWorkItem;

            // Master-detail requires a WorkRequest parent for the WorkLog.
            WorkRequest__c req = new WorkRequest__c(
                WorkItemId__c = disconnectedWorkItem.Id,
                DeliveryEntityLookup__c = vendorTypedClient.Id,
                QuotedHoursNumber__c = 5,
                HourlyRateCurrency__c = 100,
                StatusPk__c = 'Accepted'
            );
            insert req;

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c          = req.Id,
                WorkItemLookup__c     = disconnectedWorkItem.Id,
                HoursLoggedNumber__c  = 4.5,
                WorkDateDate__c       = Date.today(),
                WorkDescriptionTxt__c = 'Time against disconnected parent'
            );
            Test.stopTest();

            // T-0129 invariant: Hub-mode (upstream-to-Client) WL outbound must
            // NOT fire when parent's ClientNetworkEntity is Vendor-typed (the
            // 8.5h phantom-ledger bug class). Push-mode WL outbound to a
            // routed Vendor is a separate direction added by PR #746 and IS
            // expected to fire here (the WI itself fans out Push too via
            // DeliverySyncEngine.captureChanges, so the WL travelling
            // alongside is symmetric and correct). Assertion narrowed to
            // Hub-mode rows only (RequestLookup__c is null).
            List<SyncItem__c> hubItems = [
                SELECT Id FROM SyncItem__c
                WHERE WorkItemLookup__c = :disconnectedWorkItem.Id
                AND ObjectTypePk__c = 'WorkLog__c'
                AND RequestLookup__c = null
            ];
            System.assertEquals(0, hubItems.size(),
                'Hub-mode WL outbound must not fire when parent client entity is Vendor-typed');
        }
    }

    @IsTest
    static void testWorkLogOnConnectedParentPushesOutboundNormally() {
        // Regression: WorkItem tagged to a fully-connected client (Client/Both
        // entity type with an integration endpoint) should still produce a
        // WorkLog outbound SyncItem, matching pre-fix behaviour.
        System.runAs(testUser) {
            WorkItem__c workItem = [
                SELECT Id FROM WorkItem__c
                WHERE BriefDescriptionTxt__c = 'Client Work Item'
                LIMIT 1
            ];
            WorkRequest__c request = [
                SELECT Id FROM WorkRequest__c
                WHERE WorkItemId__c = :workItem.Id
                LIMIT 1
            ];

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c          = request.Id,
                WorkItemLookup__c     = workItem.Id,
                HoursLoggedNumber__c  = 4.0,
                WorkDateDate__c       = Date.today(),
                WorkDescriptionTxt__c = 'Time against connected parent'
            );
            Test.stopTest();

            List<SyncItem__c> items = [
                SELECT DirectionPk__c, StatusPk__c FROM SyncItem__c
                WHERE WorkItemLookup__c = :workItem.Id
                AND ObjectTypePk__c = 'WorkLog__c'
            ];
            System.assertEquals(1, items.size(),
                'WorkLog for a connected client WorkItem should still create one outbound SyncItem');
            System.assertEquals('Outbound', items[0].DirectionPk__c, 'Expected Outbound direction');
            System.assertEquals('Queued', items[0].StatusPk__c, 'Expected Queued status for fresh outbound item');
        }
    }

    /**
     * @description GSID inheritance across relay hops (fix/sync-worklog-idempotency).
     *              A WorkLog that arrived via an inbound relay carries an inbound
     *              SyncItem ledger row stamped with the ORIGIN GlobalSourceId.
     *              When this org re-emits the WorkLog outbound, the SyncItem and
     *              its payload must carry that ORIGIN gsid — not re-mint to the
     *              local wl.Id — so the cross-path dedup survives client → Nimba →
     *              dh-prod. Drives the real trigger path via onAfterInsert.
     */
    @IsTest
    static void testWorkLogOutboundInheritsOriginGlobalSourceId() {
        System.runAs(testUser) {
            WorkItem__c workItem = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            // Insert the WorkLog WITHOUT firing the after-logic so we can seed
            // the inbound ledger row that simulates this WorkLog having relayed
            // in from an upstream org.
            DeliveryTriggerControl.disableAfterLogic();
            WorkLog__c relayed = new WorkLog__c(
                RequestId__c = request.Id,
                WorkItemLookup__c = workItem.Id,
                HoursLoggedNumber__c = 3.0,
                WorkDateDate__c = Date.today(),
                WorkDescriptionTxt__c = 'Relayed log'
            );
            insert relayed;

            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkLog__c',
                RemoteExternalIdTxt__c = 'UPSTREAM-WL-SOURCE',
                GlobalSourceIdTxt__c = 'ORIGIN-WL-GSID',
                LocalRecordIdTxt__c = relayed.Id,
                WorkItemLookup__c = workItem.Id
            );
            DeliveryTriggerControl.enableAfterLogic();

            Test.startTest();
            DeliveryWorkLogTriggerHandler.onAfterInsert(new List<WorkLog__c>{ relayed });
            Test.stopTest();

            List<SyncItem__c> outbound = [
                SELECT GlobalSourceIdTxt__c, PayloadTxt__c FROM SyncItem__c
                WHERE LocalRecordIdTxt__c = :relayed.Id
                AND DirectionPk__c = 'Outbound'
                AND ObjectTypePk__c = 'WorkLog__c'
            ];
            System.assertEquals(1, outbound.size(), 'One outbound WorkLog SyncItem should be emitted');
            System.assertEquals('ORIGIN-WL-GSID', outbound[0].GlobalSourceIdTxt__c,
                'Outbound must inherit the ORIGIN GlobalSourceId, not re-mint to the local wl.Id');
            System.assert(outbound[0].PayloadTxt__c.contains('ORIGIN-WL-GSID'),
                'Payload GlobalSourceId must also carry the inherited origin id');
            System.assert(!outbound[0].PayloadTxt__c.contains('"GlobalSourceId":"' + relayed.Id + '"'),
                'Payload must NOT re-mint GlobalSourceId to the local record Id');
        }
    }

    @IsTest
    static void testBulkApproval() {
        System.runAs(testUser) {
            // Enable approval
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            settings.RequireWorkLogApprovalDateTime__c = Datetime.now();
            upsert settings;

            WorkItem__c workItem   = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
            WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];

            // Insert 20 Draft WorkLogs
            List<WorkLog__c> draftLogs = new List<WorkLog__c>();
            for (Integer i = 0; i < 20; i++) {
                draftLogs.add(new WorkLog__c(
                    RequestId__c           = request.Id,
                    WorkItemLookup__c            = workItem.Id,
                    HoursLoggedNumber__c   = 1.0,
                    WorkDateDate__c        = Date.today(),
                    WorkDescriptionTxt__c  = 'Bulk test log ' + i,
                    StatusPk__c            = 'Draft'
                ));
            }
            insert draftLogs;

            // Verify no SyncItems yet
            List<SyncItem__c> beforeItems = [SELECT Id FROM SyncItem__c WHERE WorkItemLookup__c = :workItem.Id AND ObjectTypePk__c = 'WorkLog__c'];
            System.assertEquals(0, beforeItems.size(), 'No SyncItems before bulk approval');

            // Approve all in one DML
            Test.startTest();
            for (WorkLog__c wl : draftLogs) {
                wl.StatusPk__c = 'Approved';
            }
            update draftLogs;
            Test.stopTest();

            List<SyncItem__c> afterItems = [SELECT Id FROM SyncItem__c WHERE WorkItemLookup__c = :workItem.Id AND ObjectTypePk__c = 'WorkLog__c'];
            System.assertEquals(20, afterItems.size(), 'Bulk approval should create 20 SyncItems');
        }
    }

    /**
     * @description Regression test for Push-mode WorkLog routing. Pre-fix the
     *              WL handler only emitted Hub-mode (upstream-to-Client)
     *              SyncItems, so an org whose only NetworkEntity edges are
     *              Vendor entries (e.g. client-prod, where Cloud Nimbus is a
     *              Vendor and there are no Client entities) silently dropped
     *              every WL outbound. Empirically, worklogs inserted on
     *              client-prod produced zero SyncItems and had to be
     *              manually mirrored to dh-prod for an invoice.
     *              Post-fix the WL also fans out via active WorkRequest
     *              bridges to Vendor/Both entities with endpoints.
     */
    @IsTest
    static void testWorkLogPushModeViaVendorRoute() {
        System.runAs(testUser) {
            // Build an isolated client-prod-shaped scenario inside the test:
            // only a Vendor entity (no Client), parent WI with no
            // ClientNetworkEntityLookup, and an active WorkRequest bridge
            // routing to that Vendor (with endpoint URL). Pre-fix this
            // produced zero SyncItems on client-prod; post-fix one Push-mode
            // SyncItem should fire.
            NetworkEntity__c pushVendor = new NetworkEntity__c(
                Name = 'Push-Mode Vendor',
                EntityTypePk__c = 'Vendor',
                StatusPk__c = 'Active',
                IntegrationEndpointUrlTxt__c = 'https://push-vendor.example.com'
            );
            insert pushVendor;

            WorkItem__c pushWi = new WorkItem__c(
                BriefDescriptionTxt__c = 'Push-mode WI (no client)',
                StageNamePk__c = 'In Development'
            );
            insert pushWi;

            WorkRequest__c pushReq = new WorkRequest__c(
                WorkItemId__c = pushWi.Id,
                DeliveryEntityLookup__c = pushVendor.Id,
                QuotedHoursNumber__c = 10,
                HourlyRateCurrency__c = 100,
                StatusPk__c = 'Accepted',
                RemoteWorkItemIdTxt__c = 'REMOTE-VENDOR-WI-001'
            );
            insert pushReq;

            Test.startTest();
            insert new WorkLog__c(
                RequestId__c           = pushReq.Id,
                WorkItemLookup__c      = pushWi.Id,
                HoursLoggedNumber__c   = 4.5,
                WorkDateDate__c        = Date.today(),
                WorkDescriptionTxt__c  = 'Push-mode regression test'
            );
            Test.stopTest();

            List<SyncItem__c> items = [
                SELECT Id, ObjectTypePk__c, DirectionPk__c, StatusPk__c, RequestLookup__c, PayloadTxt__c
                FROM SyncItem__c
                WHERE WorkItemLookup__c = :pushWi.Id
                AND ObjectTypePk__c = 'WorkLog__c'
            ];
            System.assertEquals(1, items.size(),
                'Push-mode WL outbound should produce one SyncItem when parent WI has a routed Vendor request');
            System.assertEquals('Outbound', items[0].DirectionPk__c);
            System.assertEquals('Queued', items[0].StatusPk__c);
            System.assertEquals(pushReq.Id, items[0].RequestLookup__c,
                'Push-mode SyncItem must carry RequestLookup__c so the dispatcher routes via the vendor endpoint');
            System.assert(items[0].PayloadTxt__c.contains('REMOTE-VENDOR-WI-001'),
                'Payload must include the remote WorkItem Id as TargetId for vendor-side ingestor');
            System.assert(items[0].PayloadTxt__c.contains('HoursLoggedNumber__c'),
                'Payload must carry the hours field');
        }
    }

    // ── Invoiced-month lockout on update / delete ──────────────────────

    /**
     * @description Inserts one log in the prior month and one today BEFORE the
     *              lockout is configured, then turns the lockout on with
     *              day 1 / hour 0 so "past lockout" is true on every day of
     *              every month (the test never depends on the CI date).
     * @return [priorMonthLog, currentMonthLog]
     */
    private static List<WorkLog__c> seedLogsThenLock() {
        WorkItem__c workItem = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Client Work Item' LIMIT 1];
        WorkRequest__c request = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :workItem.Id LIMIT 1];
        Date priorMonthDate = Date.today().toStartOfMonth().addDays(-5);
        WorkLog__c prior = new WorkLog__c(
            WorkItemLookup__c = workItem.Id, RequestId__c = request.Id,
            HoursLoggedNumber__c = 2, WorkDateDate__c = priorMonthDate
        );
        WorkLog__c current = new WorkLog__c(
            WorkItemLookup__c = workItem.Id, RequestId__c = request.Id,
            HoursLoggedNumber__c = 3, WorkDateDate__c = Date.today()
        );
        DeliveryTriggerControl.disableAfterLogic();
        insert new List<WorkLog__c>{ prior, current };
        DeliveryTriggerControl.enableAfterLogic();

        DeliveryHubSettings__c s = DeliveryHubSettings__c.getOrgDefaults();
        s.InvoiceHourLockoutDayNumber__c = 1;
        s.InvoiceHourLockoutTimeNumber__c = 0;
        upsert s;
        return new List<WorkLog__c>{ prior, current };
    }

    @IsTest
    static void testLockoutBlocksHoursEditInLockedMonth() {
        System.runAs(testUser) {
            List<WorkLog__c> logs = seedLogsThenLock();
            Test.startTest();
            Database.SaveResult lockedEdit = Database.update(
                new WorkLog__c(Id = logs[0].Id, HoursLoggedNumber__c = 9), false);
            Database.SaveResult openEdit = Database.update(
                new WorkLog__c(Id = logs[1].Id, HoursLoggedNumber__c = 4), false);
            Test.stopTest();
            System.assertEquals(false, lockedEdit.isSuccess(), 'editing hours in a locked month must be blocked');
            System.assertEquals(true, openEdit.isSuccess(), 'editing a current-month log is still allowed');
            System.assertEquals(2, [SELECT HoursLoggedNumber__c FROM WorkLog__c WHERE Id = :logs[0].Id].HoursLoggedNumber__c,
                'the locked log keeps its hours');
        }
    }

    @IsTest
    static void testLockoutBlocksMovingLogsAcrossTheLock() {
        System.runAs(testUser) {
            List<WorkLog__c> logs = seedLogsThenLock();
            Date lockedDate = Date.today().toStartOfMonth().addDays(-3);
            Test.startTest();
            Database.SaveResult moveIn = Database.update(
                new WorkLog__c(Id = logs[1].Id, WorkDateDate__c = lockedDate), false);
            Database.SaveResult moveOut = Database.update(
                new WorkLog__c(Id = logs[0].Id, WorkDateDate__c = Date.today()), false);
            Test.stopTest();
            System.assertEquals(false, moveIn.isSuccess(), 'moving a log INTO a locked month must be blocked');
            System.assertEquals(false, moveOut.isSuccess(), 'moving a log OUT OF a locked month must be blocked');
        }
    }

    @IsTest
    static void testLockoutBlocksDeleteInLockedMonthOnly() {
        System.runAs(testUser) {
            List<WorkLog__c> logs = seedLogsThenLock();
            Test.startTest();
            Database.DeleteResult lockedDelete = Database.delete(logs[0].Id, false);
            Database.DeleteResult openDelete = Database.delete(logs[1].Id, false);
            Test.stopTest();
            System.assertEquals(false, lockedDelete.isSuccess(), 'deleting a locked-month log must be blocked');
            System.assertEquals(true, openDelete.isSuccess(), 'deleting a current-month log is allowed');
        }
    }

    @IsTest
    static void testUnrelatedEditOnLockedLogIsAllowed() {
        System.runAs(testUser) {
            List<WorkLog__c> logs = seedLogsThenLock();
            Test.startTest();
            Database.SaveResult notesEdit = Database.update(
                new WorkLog__c(Id = logs[0].Id, WorkDescriptionTxt__c = 'typo fix'), false);
            Test.stopTest();
            System.assertEquals(true, notesEdit.isSuccess(),
                'only hours / work-date changes are locked; a notes edit is fine');
        }
    }
}
