/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Verifies inbound ingestion logic with namespace awareness.
 * V2 Architecture: Tests both Downstream (Request) and Upstream (Ledger) DAG traversal.
 * @author Cloud Nimbus LLC
 */
@IsTest
private class DeliverySyncItemIngestorTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    @TestSetup
    static void makeData() {
        // 1. Create Upstream Client Entity
        NetworkEntity__c client = new NetworkEntity__c(
            Name = 'Upstream Client', 
            EntityTypePk__c = 'Client', 
            StatusPk__c = 'Active'
        );
        insert client;

        // 2. Create Work Item linked to Upstream Client
        WorkItem__c t = new WorkItem__c(
            BriefDescriptionTxt__c = 'Base Work Item',
            ClientNetworkEntityLookup__c = client.Id
        );
        insert t;

        // 3. Create Downstream Request Bridge
        insert new WorkRequest__c(
            WorkItemId__c = t.Id,
            RemoteWorkItemIdTxt__c = 'REMOTE-123',
            StatusPk__c = 'Active'
        );
        
        // 4. Create an Upstream Ledger Entry (Simulating a workItem that came from the Client)
        insert new SyncItem__c(
            DirectionPk__c = 'Inbound',
            StatusPk__c = 'Synced',
            ObjectTypePk__c = 'WorkItem__c',
            RemoteExternalIdTxt__c = 'REMOTE-CLIENT-WORKITEM-1',
            LocalRecordIdTxt__c = t.Id,
            WorkItemLookup__c = t.Id
        );
    }

    @IsTest
    static void testProcessInboundWorkItemUpdateDownstreamEdge() {
        System.runAs(testUser) {
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-123',
                'BriefDescriptionTxt__c' => 'Updated via Inbound Sync'
            };

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            WorkItem__c updated = [SELECT BriefDescriptionTxt__c FROM WorkItem__c LIMIT 1];
            System.assertEquals('Updated via Inbound Sync', updated.BriefDescriptionTxt__c, 'Work item description should be updated via robust field mapping');

            // V2 Verification: Engine memory should have captured the Request ID to block echoes
            System.assert(DeliverySyncEngine.blockedOrigins.size() > 0, 'Origin edge should be blocked for echo suppression');
        }
    }

    @IsTest
    static void testProcessInboundWorkItemTranslatesParentFk() {
        // Regression guard: when an inbound WorkItem payload carries a
        // ParentWorkItemLookup__c with a sender-org Id, the ingestor must
        // translate it to the local twin via the SyncItem ledger before write.
        // Without this, gantt nesting breaks on subscriber orgs (children
        // arrive flat because the cross-org parent Id can't resolve locally).
        System.runAs(testUser) {
            // The TestSetup ledger entry maps RemoteExternalIdTxt__c =
            // 'REMOTE-CLIENT-WORKITEM-1' → LocalRecordIdTxt__c = base WorkItem Id.
            WorkItem__c localParent = [SELECT Id FROM WorkItem__c LIMIT 1];

            // Insert a separate WorkItem that the inbound payload will update.
            // Use the existing ledger row so processInboundItem treats it as an UPDATE.
            // (We re-target the ledger to a NEW child so the existing one stays for other tests.)
            WorkItem__c child = new WorkItem__c(BriefDescriptionTxt__c = 'Pre-existing child');
            insert child;
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'REMOTE-CHILD-001',
                LocalRecordIdTxt__c = child.Id,
                WorkItemLookup__c = child.Id
            );

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-CHILD-001',
                'BriefDescriptionTxt__c' => 'Child arrived via inbound sync',
                // Cross-org parent Id — must NOT be written verbatim
                'ParentWorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1'
            };

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            WorkItem__c after = [SELECT ParentWorkItemLookup__c, BriefDescriptionTxt__c FROM WorkItem__c WHERE Id = :child.Id];
            System.assertEquals(localParent.Id, after.ParentWorkItemLookup__c,
                'Ingestor must translate the cross-org parent Id to the local twin via the SyncItem ledger');
            System.assertEquals('Child arrived via inbound sync', after.BriefDescriptionTxt__c,
                'Other fields must still flow through mapFields after parent translation');
        }
    }

    @IsTest
    static void testProcessInboundCommentInsertDownstreamEdge() {
        System.runAs(testUser) {
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-COMM-456',
                'TargetId' => 'REMOTE-123', // Matches the Request Bridge
                'BodyTxt__c' => 'New Inbound Comment',
                'AuthorTxt__c' => 'Vendor'
            };

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkItemComment__c', payload);
            Test.stopTest();

            // Verify insertion
            WorkItemComment__c comm = [SELECT BodyTxt__c FROM WorkItemComment__c WHERE AuthorTxt__c = 'Vendor' LIMIT 1];
            System.assertNotEquals(null, comm, 'Comment should be inserted');

            // Verify V2 Ledger Routing
            SyncItem__c ledger = [SELECT ObjectTypePk__c, RequestLookup__c FROM SyncItem__c WHERE RemoteExternalIdTxt__c = 'REMOTE-COMM-456' LIMIT 1];
            System.assert(ledger.ObjectTypePk__c.contains('WorkItemComment__c'), 'Ledger must have valid ObjectTypePk__c value');
            System.assertNotEquals(null, ledger.RequestLookup__c, 'V2 DAG Rule: RequestId__c MUST be stamped on the inbound ledger item to log the routing edge.');
        }
    }
    
    @IsTest
    static void testProcessInboundCommentInsertUpstreamEdge() {
        System.runAs(testUser) {
            // TargetId points to the Client's remote ID stored in the Ledger (no WorkRequest__c bridge exists for this)
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-COMM-789',
                'TargetId' => 'REMOTE-CLIENT-WORKITEM-1', 
                'BodyTxt__c' => 'Upstream Client Comment',
                'AuthorTxt__c' => 'Client'
            };

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkItemComment__c', payload);
            Test.stopTest();

            // Verify insertion
            WorkItemComment__c comm = [SELECT BodyTxt__c FROM WorkItemComment__c WHERE AuthorTxt__c = 'Client' LIMIT 1];
            System.assertNotEquals(null, comm, 'Comment should be inserted');

            // Verify V2 Ledger Routing & Upstream Echo Suppression
            SyncItem__c ledger = [SELECT ObjectTypePk__c, RequestLookup__c FROM SyncItem__c WHERE RemoteExternalIdTxt__c = 'REMOTE-COMM-789' LIMIT 1];
            System.assertEquals(null, ledger.RequestLookup__c, 'V2 DAG Rule: RequestId__c must be NULL since this came from an upstream Client Ledger translation.');
            System.assert(DeliverySyncEngine.blockedOrigins.size() > 0, 'The ClientNetworkEntityLookup__c must have been passed to memory to block upstream echoes.');
        }
    }

    @IsTest
    static void testProcessInboundWorkLogResolvesParentViaLedger() {
        System.runAs(testUser) {
            // Simulates a WorkLog arriving from a client org where:
            // - The parent WorkItem already exists locally (via prior sync)
            // - The payload references the remote WorkItem ID
            // - Cross-org lookup IDs in payload must be stripped before insert
            WorkItem__c localItem = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkRequest__c localReq = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :localItem.Id LIMIT 1];

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WORKLOG-001',
                'SenderOrgId' => '00D_MOCK_ORG_ID',
                'GlobalSourceId' => 'REMOTE-WORKLOG-001',
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',  // remote ID — resolved via Ledger
                'RequestId__c' => 'REMOTE-REQUEST-INVALID',      // cross-org ID — must be stripped
                'HoursLoggedNumber__c' => 4.5,
                'WorkDateDate__c' => String.valueOf(Date.today()),
                'WorkDescriptionTxt__c' => 'Inbound work log test'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId, 'WorkLog should have been created');

            WorkLog__c wl = [SELECT HoursLoggedNumber__c, WorkItemLookup__c, RequestId__c, WorkDescriptionTxt__c FROM WorkLog__c WHERE Id = :resultId];
            System.assertEquals(4.5, wl.HoursLoggedNumber__c, 'Hours should be mapped from payload');
            System.assertEquals(localItem.Id, wl.WorkItemLookup__c, 'Parent WorkItem should resolve to local ID via Ledger');
            System.assertEquals(localReq.Id, wl.RequestId__c, 'RequestId should resolve to local WorkRequest, not the remote ID');
            System.assertEquals('Inbound work log test', wl.WorkDescriptionTxt__c, 'Description should be mapped');

            // Verify ledger entry was created
            SyncItem__c ledger = [SELECT RemoteExternalIdTxt__c, ObjectTypePk__c FROM SyncItem__c WHERE RemoteExternalIdTxt__c = 'REMOTE-WORKLOG-001' LIMIT 1];
            System.assert(ledger.ObjectTypePk__c.contains('WorkLog__c'), 'Ledger entry should be created for the WorkLog');
        }
    }

    @IsTest
    static void testWorkLogResolvesToLiveParentWhenLedgerHasStaleDeletedRow() {
        // Regression (dh-prod inbound stall, 2026-06-02): when a WorkItem is
        // re-created in this org, the inbound ledger holds MULTIPLE rows for the
        // same remote id — some pointing at the now-deleted predecessor. The
        // parent lookup must skip the dead row(s) and resolve the child WorkLog
        // to the LIVE WorkItem, not strand it against a deleted parent. The old
        // inline lookup took an unordered LIMIT 1 with no existence check and
        // could grab the dead id; the fix routes through findLocalId(), which
        // validates each candidate exists before returning it.
        System.runAs(testUser) {
            WorkItem__c liveWI = new WorkItem__c(BriefDescriptionTxt__c = 'Live re-created parent');
            insert liveWI;
            insert new WorkRequest__c(
                WorkItemId__c = liveWI.Id,
                RemoteWorkItemIdTxt__c = 'REMOTE-RECREATED-REQ',
                StatusPk__c = 'Active'
            );

            // A predecessor WorkItem that was later deleted — its ledger row is now stale.
            WorkItem__c deadWI = new WorkItem__c(BriefDescriptionTxt__c = 'Deleted predecessor');
            insert deadWI;
            Id deadWIId = deadWI.Id;

            // Two Inbound ledger rows for the SAME remote WorkItem id: one stale
            // (the soon-to-be-deleted predecessor) and one live.
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound', StatusPk__c = 'Synced', ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'REMOTE-RECREATED-WI', LocalRecordIdTxt__c = deadWIId
            );
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound', StatusPk__c = 'Synced', ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'REMOTE-RECREATED-WI', LocalRecordIdTxt__c = liveWI.Id
            );

            delete deadWI; // the stale ledger row now dangles at a deleted id

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WORKLOG-RECREATED-1',
                'GlobalSourceId' => 'REMOTE-WORKLOG-RECREATED-1',
                'WorkItemLookup__c' => 'REMOTE-RECREATED-WI',
                'HoursLoggedNumber__c' => 1.25,
                'WorkDateDate__c' => String.valueOf(Date.today()),
                'WorkDescriptionTxt__c' => 'Child of a re-created parent'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId,
                'WorkLog must resolve and insert — not strand against the deleted predecessor');
            WorkLog__c wl = [SELECT WorkItemLookup__c FROM WorkLog__c WHERE Id = :resultId];
            System.assertEquals(liveWI.Id, wl.WorkItemLookup__c,
                'Parent must resolve to the LIVE WorkItem, skipping the stale ledger row at the deleted id');
            System.assertNotEquals(deadWIId, wl.WorkItemLookup__c,
                'Parent must NOT resolve to the deleted predecessor id');
        }
    }

    @IsTest
    static void testFindLocalIdIgnoresNullSourceId() {
        System.runAs(testUser) {
            // When SourceId is null (e.g., from older payloads missing routing metadata),
            // findLocalId must return null — NOT match ledger entries with null RemoteExternalIdTxt__c
            Map<String, Object> payload = new Map<String, Object>{
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 2.0,
                'WorkDateDate__c' => String.valueOf(Date.today()),
                'WorkDescriptionTxt__c' => 'First log without SourceId'
            };

            Test.startTest();
            Id firstId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);

            // Second call with a different payload but also no SourceId
            Map<String, Object> payload2 = new Map<String, Object>{
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 3.0,
                'WorkDateDate__c' => String.valueOf(Date.today().addDays(-1)),
                'WorkDescriptionTxt__c' => 'Second log without SourceId'
            };
            Id secondId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload2);
            Test.stopTest();

            System.assertNotEquals(null, firstId, 'First WorkLog should be created');
            System.assertNotEquals(null, secondId, 'Second WorkLog should be created');
            System.assertNotEquals(firstId, secondId, 'Each call must create a SEPARATE WorkLog — null SourceId must not match existing ledger entries');

            Integer logCount = [SELECT COUNT() FROM WorkLog__c];
            System.assertEquals(2, logCount, 'Two distinct WorkLogs must exist');
        }
    }

    @IsTest
    static void testTargetIdPointingAtDeletedRecordFallsThroughToInsert() {
        System.runAs(testUser) {
            // Simulate the production drift scenario: a sender's bridge points
            // at a local record that we've since deleted. Without this fix the
            // receiver would Database.update on the deleted Id, get silent
            // success, and the real record would never receive the change.
            WorkItem__c stale = new WorkItem__c(BriefDescriptionTxt__c = 'Will be deleted');
            insert stale;
            Id staleId = stale.Id;
            delete stale;

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-STALE-TARGET-001',
                'TargetId' => (String) staleId,
                'BriefDescriptionTxt__c' => 'Should create new record, not silently no-op on the deleted one'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId, 'Result should be a freshly inserted record Id');
            System.assertNotEquals(staleId, resultId, 'Result must NOT be the stale deleted Id — that path is the bug we are fixing');

            WorkItem__c created = [SELECT Id, BriefDescriptionTxt__c FROM WorkItem__c WHERE Id = :resultId];
            System.assertEquals('Should create new record, not silently no-op on the deleted one', created.BriefDescriptionTxt__c);

            // The insert path also creates a ledger entry — verifying that ensures
            // future syncs for this SourceId will resolve to the freshly created record.
            SyncItem__c ledger = [SELECT LocalRecordIdTxt__c FROM SyncItem__c WHERE RemoteExternalIdTxt__c = 'REMOTE-STALE-TARGET-001' AND DirectionPk__c = 'Inbound' LIMIT 1];
            System.assertEquals((String) resultId, ledger.LocalRecordIdTxt__c, 'Ledger entry must record the new local Id so subsequent syncs auto-resolve');
        }
    }

    @IsTest
    static void testStaleLedgerEntrySkippedFavorsActiveRecord() {
        System.runAs(testUser) {
            // Older inbound created a local record that has since been deleted —
            // but a newer inbound (correctly) created a fresh active record. Both
            // ledger entries share the same RemoteExternalIdTxt__c. The resolver
            // must skip the deleted-target entry and pick the active one.
            WorkItem__c stale = new WorkItem__c(BriefDescriptionTxt__c = 'Stale duplicate');
            insert stale;
            Id staleId = stale.Id;

            WorkItem__c active = new WorkItem__c(BriefDescriptionTxt__c = 'Active canonical');
            insert active;

            // Older entry pointing at the doomed record
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'REMOTE-DUPE-WORKITEM',
                LocalRecordIdTxt__c = (String) staleId,
                WorkItemLookup__c = staleId
            );
            // Newer entry pointing at the canonical record
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'REMOTE-DUPE-WORKITEM',
                LocalRecordIdTxt__c = (String) active.Id,
                WorkItemLookup__c = active.Id
            );

            // Delete the stale record — its ledger entry remains but is now stale
            delete stale;

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-DUPE-WORKITEM',
                'BriefDescriptionTxt__c' => 'Updated via ledger fallback'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertEquals(active.Id, resultId, 'Resolver must skip the stale-target ledger entry and find the active record');
            WorkItem__c updated = [SELECT BriefDescriptionTxt__c FROM WorkItem__c WHERE Id = :active.Id];
            System.assertEquals('Updated via ledger fallback', updated.BriefDescriptionTxt__c);
        }
    }

    @IsTest
    static void testProcessInboundWorkItemAutoParentsClient() {
        System.runAs(testUser) {
            // 1. Setup a Client Network Entity with a simulated Org ID
            String simulatedOrgId = '00D_MOCK_ORG_ID';
            NetworkEntity__c clientEntity = new NetworkEntity__c(
                Name = 'Simulated Upstream Client',
                EntityTypePk__c = 'Client',
                StatusPk__c = 'Active',
                RemoteExternalIdTxt__c = simulatedOrgId // This is what the Ingestor will look for
            );
            insert clientEntity;

            // 2. Create an inbound payload simulating a brand new workItem pushed from the Client
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WORKITEM-999',
                'BriefDescriptionTxt__c' => 'Testing Auto-Parenting',
                'SenderOrgId' => simulatedOrgId // The new Identity Injection!
            };

            Test.startTest();
            // 3. Process the inbound item
            DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            // 4. Verify the Work Item was inserted AND automatically parented to the Client
            WorkItem__c insertedWorkItem = [
                SELECT Id, BriefDescriptionTxt__c, ClientNetworkEntityLookup__c 
                FROM WorkItem__c 
                WHERE BriefDescriptionTxt__c = 'Testing Auto-Parenting' 
                LIMIT 1
            ];

            System.assertNotEquals(null, insertedWorkItem, 'Work item should have been created successfully.');
            System.assertEquals(clientEntity.Id, insertedWorkItem.ClientNetworkEntityLookup__c, 'The Ingestor should have automatically stamped the ClientNetworkEntityLookup__c based on the SenderOrgId in the payload.');
        }
    }

    /**
     * @description Verifies the pull-callout ContentVersion branch: an inbound
     *              metadata-only payload should create a Queued inbound ledger
     *              row keyed to the local WorkItem — no ContentVersion insert
     *              attempted in-band. The DeliveryFileBytesFetcher Queueable
     *              takes it from there (covered by its own test).
     */
    @IsTest
    static void testInboundContentVersionPullCalloutCreatesLedger() {
        System.runAs(testUser) {
            WorkItem__c wi = [SELECT Id FROM WorkItem__c LIMIT 1];

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-CV-PULL-ABC',
                'TargetId' => 'REMOTE-123', // matches WorkRequest.RemoteWorkItemIdTxt__c
                'GlobalSourceId' => 'GSID-ABC',
                'SenderOrgId' => 'REMOTE-ORG-PULL-ABC',
                'ContentDocumentId' => 'REMOTE-CD-PULL-ABC',
                'Title' => 'Pulled file',
                'PathOnClient' => 'pulled.txt',
                'FileTransport' => 'pull-callout',
                'Sha256' => '0'.repeat(64)
            };

            // Set a mock so the enqueued DeliveryFileBytesFetcher (if it runs)
            // doesn't crash the test. We're only validating ingestor behaviour
            // here; the fetcher is covered by its own test class.
            Test.setMock(HttpCalloutMock.class, new MockBytesQuiet(500, 'noop'));

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('ContentVersion', payload);

            // Assert the ingestor's write state BEFORE Test.stopTest() flushes
            // the enqueued fetcher (which would otherwise transition the row
            // to Failed or Synced depending on peer-resolution outcome).
            System.assertNotEquals(null, resultId, 'Should return the ledger row Id');
            SyncItem__c ledger = [
                SELECT Id, DirectionPk__c, StatusPk__c, ObjectTypePk__c,
                       WorkItemLookup__c, GlobalSourceIdTxt__c
                FROM SyncItem__c
                WHERE Id = :resultId
            ];
            System.assertEquals('Inbound', ledger.DirectionPk__c, 'Should be inbound');
            System.assertEquals('Queued', ledger.StatusPk__c, 'Should be Queued awaiting the fetcher');
            System.assertEquals('ContentVersion', ledger.ObjectTypePk__c, 'Object type should be ContentVersion');
            System.assertEquals(wi.Id, ledger.WorkItemLookup__c, 'Ledger should point at the resolved local WorkItem');
            System.assertEquals('GSID-ABC', ledger.GlobalSourceIdTxt__c, 'GlobalSourceId should be recorded for idempotency');

            Test.stopTest();

            // No ContentVersion should have been inserted in-band — the fetcher
            // would have failed its lookup for the unregistered sender org and
            // written ErrorLogTxt__c rather than creating a ContentVersion.
            Integer cvCount = [SELECT COUNT() FROM ContentVersion WHERE Title = 'Pulled file'];
            System.assertEquals(0, cvCount, 'Ingestor must not insert ContentVersion directly in the pull-callout path');
        }
    }

    /**
     * @description Second pull-callout inbound with the same GlobalSourceId
     *              should NOT create a duplicate ledger row (idempotency).
     */
    @IsTest
    static void testInboundContentVersionPullCalloutIdempotent() {
        System.runAs(testUser) {
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-CV-PULL-DUPE',
                'TargetId' => 'REMOTE-123',
                'GlobalSourceId' => 'GSID-DUPE',
                'SenderOrgId' => 'REMOTE-ORG-PULL-DUPE',
                'ContentDocumentId' => 'REMOTE-CD-PULL-DUPE',
                'Title' => 'Dup file',
                'PathOnClient' => 'dup.txt',
                'FileTransport' => 'pull-callout',
                'Sha256' => null
            };

            Test.setMock(HttpCalloutMock.class, new MockBytesQuiet(500, 'noop'));

            Test.startTest();
            Id first = DeliverySyncItemIngestor.processInboundItem('ContentVersion', payload);
            Id second = DeliverySyncItemIngestor.processInboundItem('ContentVersion', payload);
            Test.stopTest();

            System.assertEquals(first, second, 'Duplicate inbound should return existing ledger Id');
            Integer count = [SELECT COUNT() FROM SyncItem__c WHERE GlobalSourceIdTxt__c = 'GSID-DUPE'];
            System.assertEquals(1, count, 'Only one ledger row should exist for a given GlobalSourceId');
        }
    }

    /**
     * @description v0.200 defense-in-depth: inbound WorkItem INSERT payloads
     *              that carry no BriefDescriptionTxt__c and no Name must
     *              throw SyncException, not create a blank WorkItem row.
     *              Prevents the "40 blank WorkItem" incident from recurring
     *              via the sync path even if the original offending client
     *              were to resurface.
     */
    @IsTest
    static void testInsertBlankWorkItemRejected() {
        System.runAs(testUser) {
            Integer beforeCount = [SELECT COUNT() FROM WorkItem__c];

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-BLANK-WI-001'
                // Intentionally no BriefDescriptionTxt__c, no Name — simulates
                // the cloudnimbus suggestedWorkRequest bug.
            };

            Boolean threw = false;
            Test.startTest();
            try {
                DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            } catch (DeliverySyncEngine.SyncException e) {
                threw = true;
                System.assert(e.getMessage().contains('Blank WorkItem create rejected'),
                    'Exception message should identify the rejection: ' + e.getMessage());
            }
            Test.stopTest();

            System.assert(threw, 'Blank WorkItem insert must throw SyncException');
            Integer afterCount = [SELECT COUNT() FROM WorkItem__c];
            System.assertEquals(beforeCount, afterCount,
                'No WorkItem row should have been created');
        }
    }

    /**
     * @description A sparse UPDATE payload (no brief, no name) should NOT
     *              be rejected — cross-org updates may intentionally send
     *              only the fields that changed. The defense is insert-only.
     */
    @IsTest
    static void testUpdateWithSparsePayloadStillAllowed() {
        System.runAs(testUser) {
            // Existing WorkItem resolves via the WorkRequest bridge for SourceId
            // REMOTE-123 (seeded in makeData). Send an update that only
            // changes StageNamePk__c — intentionally omit brief/name.
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-123',
                'StageNamePk__c' => 'In Development'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId, 'Sparse update must succeed');
            WorkItem__c updated = [SELECT StageNamePk__c, BriefDescriptionTxt__c FROM WorkItem__c WHERE Id = :resultId];
            System.assertEquals('In Development', updated.StageNamePk__c, 'Stage update should apply');
            System.assertEquals('Base Work Item', updated.BriefDescriptionTxt__c,
                'Existing brief must not be clobbered by the sparse update');
        }
    }

    /**
     * @description Regression guard for client-prod failure mode (2026-04-22):
     *              17 Inbound SyncItems stuck Failed with
     *              "Field delivery__SLAStatusTxt__c is not editable" because
     *              the sender serializes the full record — including the
     *              formula-calculated SLA status — and the receiver blindly
     *              called record.put() on every payload key that matched a
     *              target field. The fix skips fields where isCalculated()
     *              is true. This test asserts: (a) the insert succeeds even
     *              with a formula-field key in the payload, and (b) the
     *              local record's SLA status reflects the local formula
     *              evaluation — not the sender's serialized value.
     */
    @IsTest
    static void testMapFieldsSkipsCalculatedFormulaFields() {
        System.runAs(testUser) {
            // SLATargetDate__c today → formula resolves to "At Risk" (within 2d)
            // Sender sends a stale / wrong "Breached" value for the formula —
            // the receiver must ignore it and let its own formula recompute.
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-FORMULA-SKIP-001',
                'BriefDescriptionTxt__c' => 'Formula skip test',
                'StageNamePk__c' => 'In Development',
                'SLATargetDate__c' => String.valueOf(Date.today().addDays(1)),
                'SLAStatusTxt__c' => 'Breached' // sender's stale formula value
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId,
                'Insert must succeed despite payload containing formula field');
            WorkItem__c wi = [
                SELECT BriefDescriptionTxt__c, SLAStatusTxt__c, SLATargetDate__c
                FROM WorkItem__c WHERE Id = :resultId
            ];
            System.assertEquals('Formula skip test', wi.BriefDescriptionTxt__c,
                'Writable field should persist');
            // Formula should have evaluated locally — never equals the sender's "Breached"
            // because the local SLATargetDate__c is +1 day (At Risk) and stage is active.
            System.assertNotEquals('Breached', wi.SLAStatusTxt__c,
                'Formula field must reflect local evaluation, not the sender payload');
        }
    }

    /**
     * @description System-maintained fields like CreatedDate are not
     *              createable/updateable by normal users and will throw
     *              "is not editable" at DML time if blindly put(). The
     *              guard skips when both isCreateable() and isUpdateable()
     *              are false.
     */
    @IsTest
    static void testMapFieldsSkipsSystemMaintainedFields() {
        System.runAs(testUser) {
            DateTime fabricated = DateTime.newInstance(2000, 1, 1);
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-SYS-FIELD-001',
                'BriefDescriptionTxt__c' => 'System field skip test',
                'CreatedDate' => fabricated.format('yyyy-MM-dd\'T\'HH:mm:ss.SSS\'Z\'')
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId,
                'Insert must succeed despite payload containing system field');
            WorkItem__c wi = [SELECT CreatedDate, BriefDescriptionTxt__c FROM WorkItem__c WHERE Id = :resultId];
            System.assertEquals('System field skip test', wi.BriefDescriptionTxt__c);
            // Local CreatedDate should be ~now, definitely not year 2000
            System.assert(wi.CreatedDate > fabricated.addYears(5),
                'CreatedDate must reflect local system time, not the payload value');
        }
    }

    /**
     * @description Regression fence: the guard must not interfere with
     *              normal writable-field mapping for a well-formed payload.
     */
    @IsTest
    static void testMapFieldsWritesWritableFieldsNormally() {
        System.runAs(testUser) {
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WRITABLE-ONLY-001',
                'BriefDescriptionTxt__c' => 'All writable fields',
                'PriorityPk__c' => 'High',
                'StageNamePk__c' => 'In Development'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId, 'Insert must succeed');
            WorkItem__c wi = [
                SELECT BriefDescriptionTxt__c, PriorityPk__c, StageNamePk__c
                FROM WorkItem__c WHERE Id = :resultId
            ];
            System.assertEquals('All writable fields', wi.BriefDescriptionTxt__c);
            System.assertEquals('High', wi.PriorityPk__c);
            System.assertEquals('In Development', wi.StageNamePk__c);
        }
    }

    @IsTest
    static void testPredecisionalInsertRefusedWhenSettingNull() {
        // Receiving org with EnablePredecisionalIngestDateTime__c = null (default)
        // must refuse a predecisional inbound WorkItem create. Closes the QBAG-leakage
        // gap (5 sandbox proposal-staging items synced into a production org 5/5).
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        if (settings == null) {
            settings = new DeliveryHubSettings__c();
        }
        settings.EnablePredecisionalIngestDateTime__c = null;
        upsert settings;

        System.runAs(testUser) {
            // ISO 8601 format mirrors how outbound JSON.serialize shapes
            // DateTime fields on the wire — what mapFields' DateTime branch
            // expects to deserialize cleanly.
            String isoNow = DateTime.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss.SSS\'Z\'');
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-PREDECISIONAL-001',
                'BriefDescriptionTxt__c' => 'QBAG-X: predecisional sandbox item',
                'MarkedPredecisionalDateTime__c' => isoNow
            };

            Test.startTest();
            Boolean threw = false;
            String msg;
            try {
                DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            } catch (DeliverySyncEngine.SyncException e) {
                threw = true;
                msg = e.getMessage();
            }
            Test.stopTest();

            System.assert(threw, 'Predecisional inbound must be refused when receiving org has not opted in');
            System.assert(msg.contains('Predecisional WorkItem refused'),
                'Refusal message should identify the predecisional gate; got: ' + msg);

            List<WorkItem__c> created = [
                SELECT Id FROM WorkItem__c
                WHERE BriefDescriptionTxt__c = 'QBAG-X: predecisional sandbox item'
            ];
            System.assertEquals(0, created.size(), 'No WorkItem should be created when the gate refuses the inbound');
        }
    }

    @IsTest
    static void testPredecisionalInsertAllowedWhenSettingEnabled() {
        // Receiving org that opts in (e.g., a sandbox staging proposals) must
        // accept predecisional inbound WorkItems normally.
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        if (settings == null) {
            settings = new DeliveryHubSettings__c();
        }
        settings.EnablePredecisionalIngestDateTime__c = DateTime.now();
        upsert settings;

        System.runAs(testUser) {
            String isoNow = DateTime.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss.SSS\'Z\'');
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-PREDECISIONAL-002',
                'BriefDescriptionTxt__c' => 'QBAG-Y: opt-in receiver',
                'MarkedPredecisionalDateTime__c' => isoNow
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId, 'Predecisional inbound must be accepted when the gate is open');
            WorkItem__c after = [
                SELECT BriefDescriptionTxt__c, MarkedPredecisionalDateTime__c
                FROM WorkItem__c WHERE Id = :resultId
            ];
            System.assertEquals('QBAG-Y: opt-in receiver', after.BriefDescriptionTxt__c);
            System.assertNotEquals(null, after.MarkedPredecisionalDateTime__c,
                'Predecisional flag should be persisted on the receiver-side record so the receiver can re-emit it cross-org');
        }
    }

    @IsTest
    static void testNonPredecisionalInsertAllowedWhenSettingNull() {
        // Regression guard: orgs with the gate closed must still accept normal
        // (non-predecisional) inbound creates without interference.
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        if (settings == null) {
            settings = new DeliveryHubSettings__c();
        }
        settings.EnablePredecisionalIngestDateTime__c = null;
        upsert settings;

        System.runAs(testUser) {
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-NORMAL-003',
                'BriefDescriptionTxt__c' => 'Non-predecisional inbound'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkItem__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId, 'Non-predecisional inbound must pass through the closed gate');
            WorkItem__c after = [
                SELECT MarkedPredecisionalDateTime__c FROM WorkItem__c WHERE Id = :resultId
            ];
            System.assertEquals(null, after.MarkedPredecisionalDateTime__c,
                'Receiver-side flag should remain null when the source did not mark the record predecisional');
        }
    }

    /**
     * @description Minimal HttpCalloutMock for the pull-callout path —
     *              tests that exercise the ingestor enqueue a fetcher
     *              Queueable; this mock lets that Queueable fail cleanly
     *              instead of crashing the test harness.
     */
    private class MockBytesQuiet implements HttpCalloutMock {
        /** @description HTTP status to return. */
        private final Integer status;
        /** @description Response body to return. */
        private final String body;
        /**
         * @description Builds a quiet mock with the given status and body.
         * @param status HTTP status code.
         * @param body Response body as a string.
         */
        public MockBytesQuiet(Integer status, String body) {
            this.status = status;
            this.body = body;
        }
        /**
         * @description Returns the pre-configured mock HttpResponse.
         * @param req Ignored.
         * @return Mock HttpResponse.
         */
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(status);
            res.setBodyAsBlob(Blob.valueOf(body));
            return res;
        }
    }

    /**
     * @description Cross-org WorkItemDependency__c inbound — both endpoint
     *              lookups resolve via the inbound ledger, dep inserts with
     *              local FKs (not sender-org FKs which would fail).
     */
    @IsTest
    static void testInboundDependencyResolvesBothEndpointsViaLedger() {
        System.runAs(testUser) {
            // Setup: two local WorkItems + ledger entries that map them to
            // sender-org Ids. Mirrors the post-WI-sync state on the receiver.
            WorkItem__c localBlocking = new WorkItem__c(BriefDescriptionTxt__c = 'Local twin of sender Blocking');
            WorkItem__c localBlocked = new WorkItem__c(BriefDescriptionTxt__c = 'Local twin of sender Blocked');
            insert new List<WorkItem__c>{ localBlocking, localBlocked };

            insert new List<SyncItem__c>{
                new SyncItem__c(
                    DirectionPk__c = 'Inbound',
                    StatusPk__c = 'Synced',
                    ObjectTypePk__c = 'WorkItem__c',
                    RemoteExternalIdTxt__c = 'SENDER-BLOCKING-WI-1',
                    LocalRecordIdTxt__c = localBlocking.Id,
                    WorkItemLookup__c = localBlocking.Id
                ),
                new SyncItem__c(
                    DirectionPk__c = 'Inbound',
                    StatusPk__c = 'Synced',
                    ObjectTypePk__c = 'WorkItem__c',
                    RemoteExternalIdTxt__c = 'SENDER-BLOCKED-WI-1',
                    LocalRecordIdTxt__c = localBlocked.Id,
                    WorkItemLookup__c = localBlocked.Id
                )
            };

            // Inbound dep payload carries sender-org WI Ids in the lookups.
            // Without the dual-FK translation, mapFields would write those
            // sender Ids straight into the local fields and SF would reject
            // with FIELD_INTEGRITY_EXCEPTION. With the fix, ingestor
            // translates each via the ledger and inserts the dep with
            // local FKs.
            Map<String, Object> depPayload = new Map<String, Object>{
                'SourceId' => 'SENDER-DEP-1',
                'GlobalSourceId' => 'SENDER-DEP-1',
                'BlockingWorkItemLookup__c' => 'SENDER-BLOCKING-WI-1',
                'BlockedWorkItemLookup__c' => 'SENDER-BLOCKED-WI-1',
                'TypePk__c' => 'Blocks'
            };

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkItemDependency__c', depPayload);
            Test.stopTest();

            List<WorkItemDependency__c> deps = [
                SELECT Id, BlockingWorkItemLookup__c, BlockedWorkItemLookup__c, TypePk__c
                FROM WorkItemDependency__c
                WHERE BlockingWorkItemLookup__c = :localBlocking.Id
            ];
            System.assertEquals(1, deps.size(), 'Dep should be inserted with both local FKs translated');
            System.assertEquals(localBlocked.Id, deps[0].BlockedWorkItemLookup__c,
                'BlockedWorkItemLookup__c must be translated to local Id');
            System.assertEquals('Blocks', deps[0].TypePk__c, 'TypePk__c should pass through');
        }
    }

    /**
     * @description Cross-org WorkItemDependency__c inbound — when one
     *              endpoint's parent WorkItem hasn't synced locally yet,
     *              the dep is queued as Pending instead of failing with
     *              REQUIRED_FIELD_MISSING. Self-heals when the missing
     *              parent eventually arrives.
     */
    @IsTest
    static void testInboundDependencyQueuesPendingWhenEndpointMissing() {
        System.runAs(testUser) {
            // Only ONE of the two parents has a local twin. The other
            // hasn't synced yet (no ledger entry).
            WorkItem__c localBlocking = new WorkItem__c(BriefDescriptionTxt__c = 'Only Blocking landed locally');
            insert localBlocking;
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'SENDER-BLOCKING-WI-2',
                LocalRecordIdTxt__c = localBlocking.Id,
                WorkItemLookup__c = localBlocking.Id
            );

            Map<String, Object> depPayload = new Map<String, Object>{
                'SourceId' => 'SENDER-DEP-2',
                'GlobalSourceId' => 'SENDER-DEP-2',
                'BlockingWorkItemLookup__c' => 'SENDER-BLOCKING-WI-2',
                'BlockedWorkItemLookup__c' => 'SENDER-BLOCKED-WI-2-NOT-YET-LOCAL',
                'TypePk__c' => 'Blocks'
            };

            Integer beforeDepCount = [SELECT COUNT() FROM WorkItemDependency__c];

            Test.startTest();
            Id pendingId = DeliverySyncItemIngestor.processInboundItem('WorkItemDependency__c', depPayload);
            Test.stopTest();

            Integer afterDepCount = [SELECT COUNT() FROM WorkItemDependency__c];
            System.assertEquals(beforeDepCount, afterDepCount,
                'Dep must NOT be inserted when an endpoint parent is unresolved — must queue Pending');
            System.assertNotEquals(null, pendingId, 'Pending SyncItem Id should be returned');
        }
    }

    /**
     * @description Cross-path dedup regression guard. When the same record
     *              arrives via two different sync paths (e.g. client → dh-prod
     *              direct AND client → Nimba → dh-prod), the two payloads carry
     *              DIFFERENT SourceIds (each path's immediate-sender record Id)
     *              but the SAME GlobalSourceId (origin record Id). Pre-fix:
     *              findLocalId returned null on the second path's SourceId
     *              and the ingestor inserted a duplicate. Post-fix:
     *              findLocalIdByGlobalSource finds the existing local twin
     *              via the GlobalSourceId stamp on the first path's ledger
     *              entry, the second path becomes an UPDATE.
     *
     *              Scenario: dh-prod's perspective. WorkItem X originates
     *              on the client org. Path A: client → dh-prod direct (SourceId = the client's
     *              record Id). Path B: client → Nimba → dh-prod (SourceId =
     *              Nimba's record Id, GlobalSourceId = the client's record Id).
     *              Both should result in ONE local WI on dh-prod.
     */
    @IsTest
    static void testInboundCrossPathDedupViaGlobalSourceId() {
        System.runAs(testUser) {
            // Path A already happened: an existing local WorkItem exists, with
            // an inbound ledger entry that recorded the client's GlobalSourceId.
            WorkItem__c existingLocal = new WorkItem__c(BriefDescriptionTxt__c = 'Path-A-arrived');
            insert existingLocal;
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'CLIENT-PATH-A-SOURCE',
                GlobalSourceIdTxt__c = 'CLIENT-ORIGIN-RECORD-ID',
                LocalRecordIdTxt__c = existingLocal.Id,
                WorkItemLookup__c = existingLocal.Id
            );

            // Path B arrives: different SourceId (Nimba's record Id), same
            // GlobalSourceId. Without the cross-path dedup, the ingestor
            // would findLocalId(NIMBA-PATH-B-SOURCE) → null → INSERT new
            // duplicate WorkItem.
            Map<String, Object> pathBPayload = new Map<String, Object>{
                'SourceId' => 'NIMBA-PATH-B-SOURCE',
                'GlobalSourceId' => 'CLIENT-ORIGIN-RECORD-ID',
                'BriefDescriptionTxt__c' => 'Path-B-arrived (should update Path A record, not insert)'
            };

            Integer beforeCount = [SELECT COUNT() FROM WorkItem__c];

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkItem__c', pathBPayload);
            Test.stopTest();

            Integer afterCount = [SELECT COUNT() FROM WorkItem__c];
            System.assertEquals(beforeCount, afterCount,
                'Cross-path dedup must reuse the existing local WI rather than insert a duplicate');

            WorkItem__c reloaded = [SELECT BriefDescriptionTxt__c FROM WorkItem__c WHERE Id = :existingLocal.Id];
            System.assertEquals('Path-B-arrived (should update Path A record, not insert)', reloaded.BriefDescriptionTxt__c,
                'Path B payload should have UPDATED the existing record (proves dedup matched)');
        }
    }

    // ── WorkLog content-dedup idempotency (fix/sync-worklog-idempotency) ──

    /**
     * @description Manual-reconciliation replay: a WorkLog exists locally with
     *              NO ledger row (inserted by hand during a catch-up). The
     *              canonical inbound payload for the SAME parent + date + hours
     *              + description must dedupe to the existing row (COUNT stays 1)
     *              and auto-heal the SourceId ledger so the next poll resolves
     *              cheaply.
     */
    @IsTest
    static void testWorkLogContentDedupOnManualReplay() {
        System.runAs(testUser) {
            WorkItem__c localItem = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkRequest__c localReq = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :localItem.Id LIMIT 1];

            // Manually-inserted WorkLog — no SyncItem ledger row for it.
            DeliveryTriggerControl.disableAfterLogic();
            WorkLog__c manual = new WorkLog__c(
                WorkItemLookup__c = localItem.Id,
                RequestId__c = localReq.Id,
                HoursLoggedNumber__c = 4.50,
                WorkDateDate__c = Date.newInstance(2026, 5, 1),
                WorkDescriptionTxt__c = 'Backfilled by hand'
            );
            insert manual;
            DeliveryTriggerControl.enableAfterLogic();

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WL-CONTENT-001',
                'GlobalSourceId' => 'REMOTE-WL-CONTENT-001',
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 4.5,
                'WorkDateDate__c' => '2026-05-01',
                'WorkDescriptionTxt__c' => 'Backfilled by hand'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            System.assertEquals(manual.Id, resultId,
                'Inbound must dedupe to the manually-inserted WorkLog via content match');
            Integer count = [SELECT COUNT() FROM WorkLog__c];
            System.assertEquals(1, count, 'Content dedup must NOT insert a billing-corrupting twin');

            // Auto-heal: a ledger row for the SourceId must now exist so the
            // next poll resolves via findLocalId, not the content query.
            List<SyncItem__c> ledger = [
                SELECT LocalRecordIdTxt__c FROM SyncItem__c
                WHERE DirectionPk__c = 'Inbound'
                AND ObjectTypePk__c = 'WorkLog__c'
                AND RemoteExternalIdTxt__c = 'REMOTE-WL-CONTENT-001'
            ];
            System.assertEquals(1, ledger.size(),
                'Content-matched UPDATE must auto-heal the SourceId ledger');
            System.assertEquals((String) manual.Id, ledger[0].LocalRecordIdTxt__c,
                'Healed ledger row must point at the deduped local WorkLog');
        }
    }

    /**
     * @description Distinct same-day logs (different hours) must NOT be merged
     *              by the content fallback — two separate rows survive.
     */
    @IsTest
    static void testWorkLogContentDedupDistinctHoursPreserved() {
        System.runAs(testUser) {
            WorkItem__c localItem = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkRequest__c localReq = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :localItem.Id LIMIT 1];

            DeliveryTriggerControl.disableAfterLogic();
            insert new WorkLog__c(
                WorkItemLookup__c = localItem.Id,
                RequestId__c = localReq.Id,
                HoursLoggedNumber__c = 2.00,
                WorkDateDate__c = Date.newInstance(2026, 5, 2),
                WorkDescriptionTxt__c = 'Same day, different hours'
            );
            DeliveryTriggerControl.enableAfterLogic();

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WL-DISTINCT-HOURS',
                'GlobalSourceId' => 'REMOTE-WL-DISTINCT-HOURS',
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 3.0,
                'WorkDateDate__c' => '2026-05-02',
                'WorkDescriptionTxt__c' => 'Same day, different hours'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            System.assertNotEquals(null, resultId, 'Distinct-hours log must be inserted');
            Integer count = [SELECT COUNT() FROM WorkLog__c];
            System.assertEquals(2, count, 'Different hours must NOT dedupe — two rows expected');
        }
    }

    /**
     * @description Logs differing ONLY by description must remain distinct.
     */
    @IsTest
    static void testWorkLogContentDedupDistinctDescriptionPreserved() {
        System.runAs(testUser) {
            WorkItem__c localItem = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkRequest__c localReq = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :localItem.Id LIMIT 1];

            DeliveryTriggerControl.disableAfterLogic();
            insert new WorkLog__c(
                WorkItemLookup__c = localItem.Id,
                RequestId__c = localReq.Id,
                HoursLoggedNumber__c = 1.00,
                WorkDateDate__c = Date.newInstance(2026, 5, 3),
                WorkDescriptionTxt__c = 'Morning standup'
            );
            DeliveryTriggerControl.enableAfterLogic();

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WL-DISTINCT-DESC',
                'GlobalSourceId' => 'REMOTE-WL-DISTINCT-DESC',
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 1.0,
                'WorkDateDate__c' => '2026-05-03',
                'WorkDescriptionTxt__c' => 'Afternoon code review'
            };

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            Integer count = [SELECT COUNT() FROM WorkLog__c];
            System.assertEquals(2, count, 'Different description must NOT dedupe — two rows expected');
        }
    }

    /**
     * @description Hours scale normalization: payload 4.5 must dedupe against an
     *              existing 4.50 row (both normalized to scale 2).
     */
    @IsTest
    static void testWorkLogContentDedupHoursScale() {
        System.runAs(testUser) {
            WorkItem__c localItem = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkRequest__c localReq = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :localItem.Id LIMIT 1];

            DeliveryTriggerControl.disableAfterLogic();
            WorkLog__c existing = new WorkLog__c(
                WorkItemLookup__c = localItem.Id,
                RequestId__c = localReq.Id,
                HoursLoggedNumber__c = 4.50,
                WorkDateDate__c = Date.newInstance(2026, 5, 4),
                WorkDescriptionTxt__c = 'Scale test'
            );
            insert existing;
            DeliveryTriggerControl.enableAfterLogic();

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WL-SCALE',
                'GlobalSourceId' => 'REMOTE-WL-SCALE',
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 4.5,
                'WorkDateDate__c' => '2026-05-04',
                'WorkDescriptionTxt__c' => 'Scale test'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            System.assertEquals(existing.Id, resultId,
                '4.5 payload must dedupe to existing 4.50 row after scale-2 normalization');
            Integer count = [SELECT COUNT() FROM WorkLog__c];
            System.assertEquals(1, count, 'Scale-equivalent hours must dedupe to one row');
        }
    }

    /**
     * @description Ledger match wins: when an inbound ledger row for the
     *              SourceId already exists, the ingestor must UPDATE that exact
     *              record — the content fallback must not be consulted (no
     *              accidental merge into a different content-identical row).
     */
    @IsTest
    static void testWorkLogLedgerMatchTakesPrecedenceOverContent() {
        System.runAs(testUser) {
            WorkItem__c localItem = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkRequest__c localReq = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :localItem.Id LIMIT 1];

            DeliveryTriggerControl.disableAfterLogic();
            // The ledger-targeted record.
            WorkLog__c ledgerTarget = new WorkLog__c(
                WorkItemLookup__c = localItem.Id,
                RequestId__c = localReq.Id,
                HoursLoggedNumber__c = 5.00,
                WorkDateDate__c = Date.newInstance(2026, 5, 5),
                WorkDescriptionTxt__c = 'Ledger target'
            );
            // A content-identical decoy that the content path COULD match if
            // the ledger lookup were skipped.
            WorkLog__c contentDecoy = new WorkLog__c(
                WorkItemLookup__c = localItem.Id,
                RequestId__c = localReq.Id,
                HoursLoggedNumber__c = 6.00,
                WorkDateDate__c = Date.newInstance(2026, 5, 5),
                WorkDescriptionTxt__c = 'Content decoy'
            );
            insert new List<WorkLog__c>{ ledgerTarget, contentDecoy };
            DeliveryTriggerControl.enableAfterLogic();

            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkLog__c',
                RemoteExternalIdTxt__c = 'REMOTE-WL-LEDGER-WINS',
                LocalRecordIdTxt__c = ledgerTarget.Id,
                WorkItemLookup__c = localItem.Id
            );

            // Payload matches the DECOY's content but carries the ledger SourceId.
            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WL-LEDGER-WINS',
                'GlobalSourceId' => 'REMOTE-WL-LEDGER-WINS',
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 6.0,
                'WorkDateDate__c' => '2026-05-05',
                'WorkDescriptionTxt__c' => 'Content decoy'
            };

            Test.startTest();
            Id resultId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            System.assertEquals(ledgerTarget.Id, resultId,
                'Ledger match must win — content fallback must not be consulted when SourceId resolves');
            Integer count = [SELECT COUNT() FROM WorkLog__c];
            System.assertEquals(2, count, 'No new row; ledger-targeted record updated in place');
        }
    }

    /**
     * @description Re-poll idempotency: once the ledger row exists (after the
     *              first content-matched ingest), re-ingesting the same payload
     *              must resolve via the ledger and not create a new row.
     */
    @IsTest
    static void testWorkLogContentDedupRepollIdempotent() {
        System.runAs(testUser) {
            WorkItem__c localItem = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkRequest__c localReq = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :localItem.Id LIMIT 1];

            DeliveryTriggerControl.disableAfterLogic();
            insert new WorkLog__c(
                WorkItemLookup__c = localItem.Id,
                RequestId__c = localReq.Id,
                HoursLoggedNumber__c = 7.00,
                WorkDateDate__c = Date.newInstance(2026, 5, 6),
                WorkDescriptionTxt__c = 'Re-poll test'
            );
            DeliveryTriggerControl.enableAfterLogic();

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-WL-REPOLL',
                'GlobalSourceId' => 'REMOTE-WL-REPOLL',
                'WorkItemLookup__c' => 'REMOTE-CLIENT-WORKITEM-1',
                'HoursLoggedNumber__c' => 7.0,
                'WorkDateDate__c' => '2026-05-06',
                'WorkDescriptionTxt__c' => 'Re-poll test'
            };

            Test.startTest();
            Id firstId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Id secondId = DeliverySyncItemIngestor.processInboundItem('WorkLog__c', payload);
            Test.stopTest();

            System.assertEquals(firstId, secondId, 'Re-poll must resolve to the same record');
            Integer count = [SELECT COUNT() FROM WorkLog__c];
            System.assertEquals(1, count, 'Re-poll after ledger heal must remain idempotent — one row');
            Integer ledgerCount = [
                SELECT COUNT() FROM SyncItem__c
                WHERE DirectionPk__c = 'Inbound' AND ObjectTypePk__c = 'WorkLog__c'
                AND RemoteExternalIdTxt__c = 'REMOTE-WL-REPOLL'
            ];
            System.assertEquals(1, ledgerCount, 'Exactly one healed ledger row — no duplicate ledger on re-poll');
        }
    }

    /**
     * @description Confirms cross-path dedup degrades gracefully when the
     *              ledger entry exists but its local record was deleted.
     *              Falls through to the normal insert path so a fresh local
     *              record gets created and a new ledger entry is written.
     */
    @IsTest
    static void testInboundCrossPathDedupSkipsDeletedLocal() {
        System.runAs(testUser) {
            WorkItem__c orphanLocal = new WorkItem__c(BriefDescriptionTxt__c = 'Will be deleted');
            insert orphanLocal;
            Id orphanId = orphanLocal.Id;
            insert new SyncItem__c(
                DirectionPk__c = 'Inbound',
                StatusPk__c = 'Synced',
                ObjectTypePk__c = 'WorkItem__c',
                RemoteExternalIdTxt__c = 'CLIENT-PATH-A-SOURCE-DELETED',
                GlobalSourceIdTxt__c = 'CLIENT-ORIGIN-DELETED-LOCAL',
                LocalRecordIdTxt__c = orphanId,
                WorkItemLookup__c = orphanId
            );
            delete orphanLocal;

            Map<String, Object> pathBPayload = new Map<String, Object>{
                'SourceId' => 'NIMBA-PATH-B-SOURCE-NEW',
                'GlobalSourceId' => 'CLIENT-ORIGIN-DELETED-LOCAL',
                'BriefDescriptionTxt__c' => 'Should INSERT (orphan local was deleted)'
            };

            Integer beforeCount = [SELECT COUNT() FROM WorkItem__c];

            Test.startTest();
            DeliverySyncItemIngestor.processInboundItem('WorkItem__c', pathBPayload);
            Test.stopTest();

            Integer afterCount = [SELECT COUNT() FROM WorkItem__c];
            System.assertEquals(beforeCount + 1, afterCount,
                'When ledger-matched local record was deleted, must insert fresh');
        }
    }

    /**
     * @description Asserts findSObjectType resolves known DH objects through
     *              the typed-token map (token path) — identity-equal to the
     *              compile-time SObjectType token — for both the bare and
     *              namespace-prefixed name forms remote payloads send, and
     *              that unknown names still return null via the
     *              getGlobalDescribe fallback.
     */
    @IsTest
    static void testFindSObjectTypeResolvesViaTokenPath() {
        System.assertEquals(WorkItem__c.SObjectType,
            DeliverySyncItemIngestor.findSObjectType('WorkItem__c'),
            'Bare WorkItem__c must resolve to the typed token');
        System.assertEquals(WorkItem__c.SObjectType,
            DeliverySyncItemIngestor.findSObjectType('delivery__WorkItem__c'),
            'Namespace-prefixed WorkItem__c must resolve to the same typed token');
        System.assertEquals(WorkItemComment__c.SObjectType,
            DeliverySyncItemIngestor.findSObjectType('WorkItemComment__c'),
            'WorkItemComment__c must resolve to the typed token');
        System.assertEquals(WorkLog__c.SObjectType,
            DeliverySyncItemIngestor.findSObjectType('WorkLog__c'),
            'WorkLog__c must resolve to the typed token');
        System.assertEquals(ContentVersion.SObjectType,
            DeliverySyncItemIngestor.findSObjectType('ContentVersion'),
            'ContentVersion must resolve to the typed token');
        System.assertEquals(null,
            DeliverySyncItemIngestor.findSObjectType('NoSuchObject__c'),
            'Unknown object names must return null from the describe fallback');
        System.assertEquals(null,
            DeliverySyncItemIngestor.findSObjectType(''),
            'Blank input must return null');
    }

    @IsTest
    static void testInboundConnectionAutoApproved() {
        System.runAs(testUser) {
            DeliveryHubSettings__c s = DeliveryHubSettings__c.getOrgDefaults();
            s.EnableAutoApproveConnectionsDateTime__c = Datetime.now();
            upsert s;

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-CONN-AUTO-1',
                'Name' => 'Auto Peer Org',
                'EntityTypePk__c' => 'Client',
                'OrgIdTxt__c' => '00DAUTO000000001AAA'
            };

            Test.startTest();
            Id createdId = DeliverySyncItemIngestor.processInboundItem('NetworkEntity__c', payload);
            Test.stopTest();

            NetworkEntity__c ne = [SELECT ConnectionStatusPk__c FROM NetworkEntity__c WHERE Id = :createdId];
            System.assertEquals('Connected', ne.ConnectionStatusPk__c,
                'Auto-approve ON must land a new inbound connection as Connected');
        }
    }

    @IsTest
    static void testInboundConnectionRequiresApproval() {
        System.runAs(testUser) {
            DeliveryHubSettings__c s = DeliveryHubSettings__c.getOrgDefaults();
            s.EnableAutoApproveConnectionsDateTime__c = null;
            upsert s;

            Map<String, Object> payload = new Map<String, Object>{
                'SourceId' => 'REMOTE-CONN-PEND-1',
                'Name' => 'Pending Peer Org',
                'EntityTypePk__c' => 'Client',
                'OrgIdTxt__c' => '00DPEND000000001AAA'
            };

            Test.startTest();
            Id createdId = DeliverySyncItemIngestor.processInboundItem('NetworkEntity__c', payload);
            Test.stopTest();

            NetworkEntity__c ne = [SELECT ConnectionStatusPk__c FROM NetworkEntity__c WHERE Id = :createdId];
            System.assertEquals('Pending Approval', ne.ConnectionStatusPk__c,
                'Auto-approve OFF must hold a new inbound connection at Pending Approval');

            List<WorkItem__c> review = [
                SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c LIKE 'Review new connection:%'
            ];
            System.assert(!review.isEmpty(),
                'A Review work item must be raised when approval is required');
        }
    }

    /**
     * @description An id inside a message is the sender's, never ours: whatever
     *              way it is written, the message makes its own record.
     */
    @IsTest
    static void testRecordIdInTheMessageIsSkipped() {
        NetworkEntity__c existing = new NetworkEntity__c(Name = 'Existing', EntityTypePk__c = 'Client', StatusPk__c = 'Active');
        insert existing;
        Test.startTest();
        for (String key : new List<String>{ 'Id', 'id', 'ID' }) {
            Id made = DeliverySyncItemIngestor.processInboundItem('NetworkEntity__c', new Map<String, Object>{
                key => String.valueOf(existing.Id), 'Name' => 'Sender ' + key, 'SourceId' => 'remote-' + key
            });
            System.assertNotEquals(existing.Id, made, 'a record of its own');
        }
        Test.stopTest();
        System.assertEquals('Existing', [SELECT Name FROM NetworkEntity__c WHERE Id = :existing.Id].Name, 'ours is untouched');
    }
}
