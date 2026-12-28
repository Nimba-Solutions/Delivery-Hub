/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Test class for DeliveryPublicApiService.
 * Validates API key authentication, entity scoping, and all REST endpoints.
 * @author Cloud Nimbus LLC
 */
@IsTest
@SuppressWarnings('PMD.CyclomaticComplexity')
private class DeliveryPublicApiServiceTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    private static final String TEST_API_KEY = 'test-api-key-abc123def456';

    @TestSetup
    static void setupData() {
        // Connected entity with API key
        NetworkEntity__c entityA = new NetworkEntity__c(
            Name = 'API Client Corp',
            EntityTypePk__c = 'Client',
            StatusPk__c = 'Active',
            ApiKeyTxt__c = TEST_API_KEY,
            ConnectionStatusPk__c = 'Connected'
        );
        // Second entity (for isolation tests)
        NetworkEntity__c entityB = new NetworkEntity__c(
            Name = 'Other Corp',
            EntityTypePk__c = 'Client',
            StatusPk__c = 'Active',
            ApiKeyTxt__c = 'other-api-key-xyz789',
            ConnectionStatusPk__c = 'Connected'
        );
        // Disabled entity
        NetworkEntity__c entityC = new NetworkEntity__c(
            Name = 'Disabled Corp',
            EntityTypePk__c = 'Client',
            StatusPk__c = 'Active',
            ApiKeyTxt__c = 'disabled-key-999',
            ConnectionStatusPk__c = 'Disabled'
        );
        insert new List<NetworkEntity__c>{ entityA, entityB, entityC };

        // Portal access records for multi-tenant testing
        List<PortalAccess__c> portalAccessRecords = new List<PortalAccess__c>{
            new PortalAccess__c(
                NetworkEntityId__c = entityA.Id,
                EmailTxt__c = 'portal@example.com',
                RolePk__c = 'Admin'
            ),
            new PortalAccess__c(
                NetworkEntityId__c = entityB.Id,
                EmailTxt__c = 'portal@example.com',
                RolePk__c = 'Member'
            )
        };
        insert portalAccessRecords;

        // Work items for Entity A
        List<WorkItem__c> items = new List<WorkItem__c>{
            new WorkItem__c(
                BriefDescriptionTxt__c = 'API Active Item',
                StageNamePk__c = 'In Development',
                PriorityPk__c = 'High',
                ActivatedDateTime__c = Datetime.now(),
                StatusPk__c = 'New',
                ClientNetworkEntityLookup__c = entityA.Id,
                DetailsTxt__c = 'Active item for API testing'
            ),
            new WorkItem__c(
                BriefDescriptionTxt__c = 'API Done Item',
                StageNamePk__c = 'Done',
                PriorityPk__c = 'Low',
                ActivatedDateTime__c = null,
                StatusPk__c = 'Closed',
                ClientNetworkEntityLookup__c = entityA.Id
            ),
            // Entity B item (isolation)
            new WorkItem__c(
                BriefDescriptionTxt__c = 'Other Corp Item',
                StageNamePk__c = 'Backlog',
                PriorityPk__c = 'Medium',
                ActivatedDateTime__c = Datetime.now(),
                StatusPk__c = 'New',
                ClientNetworkEntityLookup__c = entityB.Id
            )
        };
        insert items;

        // Work request for first item (needed for WorkLog master-detail)
        NetworkEntity__c vendorForReq = new NetworkEntity__c(
            Name = 'API Test Vendor', EntityTypePk__c = 'Vendor', StatusPk__c = 'Active'
        );
        insert vendorForReq;

        WorkRequest__c req = new WorkRequest__c(
            WorkItemId__c = items[0].Id,
            DeliveryEntityLookup__c = vendorForReq.Id,
            QuotedHoursNumber__c = 20,
            HourlyRateCurrency__c = 100,
            StatusPk__c = 'Accepted'
        );
        insert req;

        // Comment on first item
        insert new WorkItemComment__c(
            WorkItemId__c = items[0].Id,
            BodyTxt__c = 'Existing API test comment',
            AuthorTxt__c = 'Developer',
            SourcePk__c = 'Salesforce'
        );

        // Draft work log on first item (for pending-approvals / approve / reject tests)
        insert new WorkLog__c(
            RequestId__c = req.Id,
            WorkItemLookup__c = items[0].Id,
            HoursLoggedNumber__c = 2.5,
            WorkDateDate__c = Date.today(),
            WorkDescriptionTxt__c = 'Draft work log for API test',
            StatusPk__c = 'Draft'
        );
    }

    // ==========================================
    // AUTHENTICATION TESTS
    // ==========================================

    @IsTest
    static void testMissingApiKey() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/dashboard');
            RestResponse res = new RestResponse();
            // No X-Api-Key header
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(401, res.statusCode, 'Should return 401 for missing API key');
            assertErrorResponse(res, 'Missing X-Api-Key');
        }
    }

    @IsTest
    static void testInvalidApiKey() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/dashboard');
            req.addHeader('X-Api-Key', 'totally-wrong-key');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(401, res.statusCode, 'Should return 401 for invalid API key');
            assertErrorResponse(res, 'Invalid API key');
        }
    }

    @IsTest
    static void testDisabledEntityApiKey() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/dashboard');
            req.addHeader('X-Api-Key', 'disabled-key-999');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(401, res.statusCode, 'Should return 401 for disabled entity');
        }
    }

    // ==========================================
    // GET DASHBOARD
    // ==========================================

    @IsTest
    static void testGetDashboard() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/dashboard');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'), 'Should be successful');

            Map<String, Object> data = (Map<String, Object>) body.get('data');
            System.assertEquals('API Client Corp', data.get('entityName'), 'Entity name should match');
        }
    }

    // ==========================================
    // GET WORK ITEMS
    // ==========================================

    @IsTest
    static void testGetWorkItems() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/work-items');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            List<Object> data = (List<Object>) body.get('data');
            System.assertEquals(2, data.size(), 'Should return 2 items for this entity');
        }
    }

    @IsTest
    static void testGetWorkItemsWithFilter() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/work-items');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addParameter('status', 'active');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            List<Object> data = (List<Object>) body.get('data');
            System.assertEquals(1, data.size(), 'Should return only 1 active item');
        }
    }

    // ==========================================
    // GET WORK ITEM DETAIL
    // ==========================================

    @IsTest
    static void testGetWorkItemDetail() {
        System.runAs(testUser) {
            WorkItem__c item = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'API Active Item' LIMIT 1];

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/work-items/' + item.Id);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) body.get('data');
            System.assertEquals('API Active Item', data.get('title'), 'Title should match');

            List<Object> comments = (List<Object>) data.get('comments');
            System.assertEquals(1, comments.size(), 'Should have 1 comment');
        }
    }

    @IsTest
    static void testGetWorkItemDetailCrossEntityBlocked() {
        System.runAs(testUser) {
            // Entity A's key trying to access Entity B's work item
            WorkItem__c otherItem = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Other Corp Item' LIMIT 1];

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/work-items/' + otherItem.Id);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(403, res.statusCode, 'Should return 403 for cross-entity access');
            assertErrorResponse(res, 'Access denied');
        }
    }

    // ==========================================
    // GET UNKNOWN RESOURCE
    // ==========================================

    @IsTest
    static void testGetUnknownResource() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/unknown');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(404, res.statusCode, 'Should return 404 for unknown resource');
        }
    }

    // ==========================================
    // POST WORK ITEM (SUBMIT REQUEST)
    // ==========================================

    @IsTest
    static void testPostWorkItem() {
        System.runAs(testUser) {
            Map<String, Object> body = new Map<String, Object>{
                'title' => 'New API Request',
                'description' => 'Please build this feature.',
                'priority' => 'High',
                'type' => 'Internal'
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/work-items',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode, 'Should return 201 Created');
            Map<String, Object> responseBody = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            System.assertNotEquals(null, data.get('id'), 'Should return the new item Id');

            // Verify entity was auto-linked
            WorkItem__c created = [
                SELECT ClientNetworkEntityLookup__c, BriefDescriptionTxt__c
                FROM WorkItem__c
                WHERE BriefDescriptionTxt__c = '[Portal] New API Request'
                LIMIT 1
            ];
            NetworkEntity__c entityA = [SELECT Id FROM NetworkEntity__c WHERE Name = 'API Client Corp' LIMIT 1];
            System.assertEquals(entityA.Id, created.ClientNetworkEntityLookup__c, 'Should auto-link to authenticated entity');
        }
    }

    @IsTest
    static void testPostWorkItemEmptyBody() {
        System.runAs(testUser) {
            RestRequest req = new RestRequest();
            req.requestURI = '/services/apexrest/delivery/deliveryhub/v1/api/work-items';
            req.httpMethod = 'POST';
            req.addHeader('X-Api-Key', TEST_API_KEY);
            // No request body
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(400, res.statusCode, 'Should return 400 for empty body');
        }
    }

    /**
     * @description v0.200 defense-in-depth: blank-payload WorkItem creates
     *              should be rejected at the REST ingestor with a 400, not
     *              create a row with a [Portal] null title. Background: the
     *              cloudnimbus Slack approval handler once POSTed empty
     *              suggestedWorkRequest objects and dh-prod accepted them,
     *              creating 40 blank WorkItems before the client-side fix.
     */
    @IsTest
    static void testPostWorkItemBlankPayloadRejected() {
        System.runAs(testUser) {
            Map<String, Object> body = new Map<String, Object>{
                'priority' => 'High',
                'type' => 'Internal'
                // Intentionally omit title AND description — must be rejected.
            };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/work-items',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Integer beforeCount = [SELECT COUNT() FROM WorkItem__c];

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(400, res.statusCode,
                'Blank payload must be rejected with HTTP 400');
            assertErrorResponse(res, 'Blank payloads are rejected');

            Integer afterCount = [SELECT COUNT() FROM WorkItem__c];
            System.assertEquals(beforeCount, afterCount,
                'No WorkItem should have been created for the blank payload');
        }
    }

    /**
     * @description Same blank-payload scenario, but with empty-string values
     *              instead of missing keys — e.g., `{"title":"","description":""}`.
     *              Still must be rejected (String.isBlank covers both).
     */
    @IsTest
    static void testPostWorkItemEmptyStringsRejected() {
        System.runAs(testUser) {
            Map<String, Object> body = new Map<String, Object>{
                'title' => '',
                'description' => '   ',
                'priority' => 'High'
            };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/work-items',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(400, res.statusCode,
                'Empty/whitespace title+description must be rejected with HTTP 400');
        }
    }

    // ==========================================
    // POST COMMENT
    // ==========================================

    @IsTest
    static void testPostComment() {
        System.runAs(testUser) {
            WorkItem__c item = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'API Active Item' LIMIT 1];

            Map<String, Object> body = new Map<String, Object>{
                'body' => 'Comment via API'
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/work-items/' + item.Id + '/comments',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode, 'Should return 201 Created');

            Map<String, Object> responseBody = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            Id commentId = (Id) data.get('id');

            WorkItemComment__c comment = [
                SELECT BodyTxt__c, AuthorTxt__c FROM WorkItemComment__c
                WHERE Id = :commentId LIMIT 1
            ];
            System.assertEquals('Comment via API', comment.BodyTxt__c, 'Comment body should match');
            System.assertEquals('Portal User', comment.AuthorTxt__c, 'Author should be Portal User');
        }
    }

    @IsTest
    static void testPostCommentCrossEntityBlocked() {
        System.runAs(testUser) {
            WorkItem__c otherItem = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Other Corp Item' LIMIT 1];

            Map<String, Object> body = new Map<String, Object>{
                'body' => 'Sneaky cross-entity comment'
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/work-items/' + otherItem.Id + '/comments',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(403, res.statusCode, 'Should return 403 for cross-entity comment');
        }
    }

    // ==========================================
    // POST UNKNOWN RESOURCE
    // ==========================================

    @IsTest
    static void testPostUnknownResource() {
        System.runAs(testUser) {
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/unknown',
                new Map<String, Object>{ 'data' => 'test' }
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(404, res.statusCode, 'Should return 404 for unknown POST resource');
        }
    }

    // ==========================================
    // GET ACTIVITY FEED
    // ==========================================

    @IsTest
    static void testGetActivityFeed() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/activity-feed');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'), 'Should be successful');

            Map<String, Object> data = (Map<String, Object>) body.get('data');
            System.assert(data.containsKey('events'), 'Response should contain events');
            System.assert(data.containsKey('totalCount'), 'Response should contain totalCount');
            System.assert(data.containsKey('hasMore'), 'Response should contain hasMore');
        }
    }

    @IsTest
    static void testGetActivityFeedWithParams() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/activity-feed');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addParameter('filterType', 'comments');
            req.addParameter('pageOffset', '0');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'), 'Should be successful');
        }
    }

    // ==========================================
    // GET CONVERSATIONS
    // ==========================================

    @IsTest
    static void testGetConversations() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/conversations');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'), 'Should be successful');
        }
    }

    // ==========================================
    // GET PENDING APPROVALS
    // ==========================================

    @IsTest
    static void testGetPendingApprovals() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/pending-approvals');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'), 'Should be successful');

            Map<String, Object> data = (Map<String, Object>) body.get('data');
            System.assert(data.containsKey('approvals'), 'Response should contain approvals');
            System.assert(data.containsKey('totalCount'), 'Response should contain totalCount');
        }
    }

    // ==========================================
    // POST APPROVE WORKLOGS
    // ==========================================

    @IsTest
    static void testPostApproveWorkLogs() {
        System.runAs(testUser) {
            WorkLog__c wl = [SELECT Id FROM WorkLog__c WHERE StatusPk__c = 'Draft' LIMIT 1];

            Map<String, Object> body = new Map<String, Object>{
                'workLogIds' => new List<String>{ wl.Id }
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/approve-worklogs',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> responseBody = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            System.assertEquals('Approved', data.get('status'), 'Status should be Approved');
        }
    }

    // ==========================================
    // POST REJECT WORKLOGS
    // ==========================================

    @IsTest
    static void testPostRejectWorkLogs() {
        System.runAs(testUser) {
            WorkLog__c wl = [SELECT Id FROM WorkLog__c WHERE StatusPk__c = 'Draft' LIMIT 1];

            Map<String, Object> body = new Map<String, Object>{
                'workLogIds' => new List<String>{ wl.Id }
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/reject-worklogs',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> responseBody = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            System.assertEquals('Rejected', data.get('status'), 'Status should be Rejected');
        }
    }

    // ==========================================
    // API KEY GENERATION
    // ==========================================

    @IsTest
    static void testGenerateApiKey() {
        System.runAs(testUser) {
            Test.startTest();
            String key1 = DeliveryPublicApiService.generateApiKey();
            String key2 = DeliveryPublicApiService.generateApiKey();
            Test.stopTest();

            System.assertEquals(64, key1.length(), 'API key should be 64 hex characters');
            System.assertNotEquals(key1, key2, 'Generated keys should be unique');
        }
    }

    // ==========================================
    // PORTAL ACCESS — MY ENTITIES
    // ==========================================

    @IsTest
    static void testGetMyEntities() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/my-entities');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addHeader('X-Portal-User', 'portal@example.com');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'), 'Should be successful');

            List<Object> data = (List<Object>) body.get('data');
            System.assertEquals(2, data.size(), 'portal@example.com should have access to 2 entities');
        }
    }

    /** @description With the rule on, only the person's own access code opens their data; calls that name nobody still work. */
    @IsTest
    static void testPortalUserNeedsTheirCode() {
        System.runAs(testUser) {
            PortalAccess__c mine = [SELECT Id FROM PortalAccess__c WHERE EmailTxt__c = 'portal@example.com' LIMIT 1];
            mine.AccessTokenTxt__c = 'code-of-portal';
            NetworkEntity__c entity = [SELECT Id FROM NetworkEntity__c WHERE ApiKeyTxt__c = :TEST_API_KEY LIMIT 1];
            PortalAccess__c other = new PortalAccess__c(
                NetworkEntityId__c = entity.Id, EmailTxt__c = 'other@example.com', RolePk__c = 'Member', AccessTokenTxt__c = 'code-of-other');
            upsert new List<PortalAccess__c>{ mine, other };
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            settings.RequirePortalCodeDateTime__c = Datetime.now();
            upsert settings;

            Test.startTest();
            System.assertEquals(403, statusFor('my-entities', 'portal@example.com', null), 'the email alone');
            System.assertEquals(403, statusFor('my-entities', 'portal@example.com', 'code-of-other'), 'someone else\'s code');
            System.assertEquals(403, statusFor('my-entities', 'portal@example.com', 'CODE-OF-PORTAL'), 'not exactly the code');
            System.assertEquals(200, statusFor('my-entities', 'portal@example.com', 'code-of-portal'), 'their own code');
            System.assertEquals(200, statusFor('dashboard', null, null), 'a call that names nobody');
            Test.stopTest();
        }
    }

    private static Integer statusFor(String resource, String email, String code) {
        RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/' + resource);
        req.addHeader('X-Api-Key', TEST_API_KEY);
        if (email != null) {
            req.addHeader('X-Portal-User', email);
        }
        if (code != null) {
            req.addHeader('X-Portal-Token', code);
        }
        RestContext.request = req;
        RestContext.response = new RestResponse();
        DeliveryPublicApiService.handleGet();
        return RestContext.response.statusCode;
    }

    @IsTest
    static void testGetMyEntitiesMissingHeader() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/my-entities');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            // No X-Portal-User header
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(400, res.statusCode, 'Should return 400 when X-Portal-User is missing');
            assertErrorResponse(res, 'X-Portal-User header is required');
        }
    }

    // ==========================================
    // PORTAL ACCESS — ENTITY SWITCHING
    // ==========================================

    @IsTest
    static void testGetDashboardWithEntityId() {
        System.runAs(testUser) {
            NetworkEntity__c entityB = [SELECT Id FROM NetworkEntity__c WHERE Name = 'Other Corp' LIMIT 1];

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/dashboard');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addHeader('X-Portal-User', 'portal@example.com');
            req.addParameter('entityId', entityB.Id);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200 for authorized portal user');
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'), 'Should be successful');

            Map<String, Object> data = (Map<String, Object>) body.get('data');
            System.assertEquals('Other Corp', data.get('entityName'), 'Should show Other Corp dashboard');
        }
    }

    @IsTest
    static void testGetDashboardUnauthorizedEntity() {
        System.runAs(testUser) {
            // Create an entity that portal@example.com does NOT have access to
            NetworkEntity__c noAccessEntity = new NetworkEntity__c(
                Name = 'No Access Corp',
                EntityTypePk__c = 'Client',
                StatusPk__c = 'Active',
                ApiKeyTxt__c = 'no-access-key-111',
                ConnectionStatusPk__c = 'Connected'
            );
            insert noAccessEntity;

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/dashboard');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addHeader('X-Portal-User', 'portal@example.com');
            req.addParameter('entityId', noAccessEntity.Id);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(403, res.statusCode, 'Should return 403 for unauthorized entity access');
            assertErrorResponse(res, 'Portal user does not have access');
        }
    }

    @IsTest
    static void testGetDashboardBackwardCompatible() {
        System.runAs(testUser) {
            // Without X-Portal-User and entityId, should fall back to API key entity
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/dashboard');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200 with backward-compatible behavior');
            Map<String, Object> body = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) body.get('data');
            System.assertEquals('API Client Corp', data.get('entityName'), 'Should fall back to authenticated entity');
        }
    }

    // ==========================================
    // GET WORK-LOGS
    // ==========================================

    @IsTest
    static void testGetWorkLogs() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/work-logs');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode);
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'));
        }
    }

    // ==========================================
    // GET FILES
    // ==========================================

    @IsTest
    static void testGetFiles() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/files');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode);
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'));
        }
    }

    // ==========================================
    // GET BOARD-SUMMARY
    // ==========================================

    @IsTest
    static void testGetBoardSummary() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/board-summary');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            // Board summary may return null summary if AI is not configured — that's OK
            System.assertEquals(200, res.statusCode);
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'));
        }
    }

    // ==========================================
    // GET DOCUMENTS
    // ==========================================

    @IsTest
    static void testGetDocuments() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/documents');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode);
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'));
        }
    }

    // ==========================================
    // POST LOG-HOURS
    // ==========================================

    @IsTest
    static void testPostLogHours() {
        System.runAs(testUser) {
            WorkItem__c item = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'API Active Item' LIMIT 1];

            Map<String, Object> body = new Map<String, Object>{
                'workItemId' => item.Id,
                'hours' => 2.5,
                'workNotes' => 'Portal time entry',
                'workDate' => String.valueOf(Date.today())
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/log-hours',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode);
            Map<String, Object> responseBody = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            System.assertEquals('Logged', data.get('status'));
        }
    }

    @IsTest
    static void testPostLogHoursMissingFields() {
        System.runAs(testUser) {
            Map<String, Object> body = new Map<String, Object>{
                'workItemId' => null,
                'hours' => null
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/log-hours',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(400, res.statusCode);
        }
    }

    @IsTest
    static void testPostLogHoursCrossEntityBlocked() {
        System.runAs(testUser) {
            WorkItem__c otherItem = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Other Corp Item' LIMIT 1];

            Map<String, Object> body = new Map<String, Object>{
                'workItemId' => otherItem.Id,
                'hours' => 1.5,
                'workNotes' => 'Cross-entity attempt',
                'workDate' => String.valueOf(Date.today())
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/log-hours',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(403, res.statusCode, 'Should block cross-entity hour logging');
            assertErrorResponse(res, 'access denied');
        }
    }

    @IsTest
    static void testPostLogHoursCreatesActivityLog() {
        System.runAs(testUser) {
            WorkItem__c item = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'API Active Item' LIMIT 1];

            Map<String, Object> body = new Map<String, Object>{
                'workItemId' => item.Id,
                'hours' => 3.0,
                'workNotes' => 'Activity log test',
                'workDate' => String.valueOf(Date.today())
            };

            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/log-hours',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode);

            List<ActivityLog__c> logs = [
                SELECT ActionTypePk__c, RecordIdTxt__c, ComponentNameTxt__c
                FROM ActivityLog__c WHERE ActionTypePk__c = 'Portal_Hours_Logged'
            ];
            System.assertEquals(1, logs.size(), 'Should create an ActivityLog record');
            System.assertEquals(item.Id, logs[0].RecordIdTxt__c, 'ActivityLog should reference the work item');
            System.assertEquals('PortalTimeEntry', logs[0].ComponentNameTxt__c, 'ComponentName should be PortalTimeEntry');
        }
    }

    // ==========================================
    // GET WORK-LOGS WITH WORK ITEM FILTER
    // ==========================================

    @IsTest
    static void testGetWorkLogsFilteredByWorkItem() {
        System.runAs(testUser) {
            WorkItem__c item = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'API Active Item' LIMIT 1];

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/work-logs');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addParameter('workItemId', item.Id);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode);
            Map<String, Object> body = parseResponse(res);
            System.assertEquals(true, body.get('success'));

            List<Object> data = (List<Object>) body.get('data');
            for (Object entry : data) {
                Map<String, Object> log = (Map<String, Object>) entry;
                System.assertEquals(item.Id, log.get('workItemId'), 'All logs should belong to filtered work item');
            }
        }
    }

    // ==========================================
    // DOCUMENT APPROVAL TESTS
    // ==========================================

    @IsTest
    static void testPostDocumentApprove() {
        System.runAs(testUser) {
            NetworkEntity__c entity = [SELECT Id FROM NetworkEntity__c WHERE Name = 'API Client Corp' LIMIT 1];
            DeliveryTriggerControl.runAfterLogic = false;
            Id docId = DeliveryDocumentController.generateDocument(
                entity.Id, 'Invoice',
                Date.newInstance(2026, 3, 1), Date.newInstance(2026, 3, 31), null
            );
            DeliveryDocumentController.updateDocumentStatus(docId, 'Sent');
            DeliveryDocument__c doc = [SELECT PublicTokenTxt__c FROM DeliveryDocument__c WHERE Id = :docId];

            Map<String, Object> body = new Map<String, Object>{ 'token' => doc.PublicTokenTxt__c };
            RestRequest req = buildPostRequest('/services/apexrest/delivery/deliveryhub/v1/api/document-approve', body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> result = parseResponse(res);
            System.assertEquals(true, result.get('success'), 'Should be successful');
            Map<String, Object> data = (Map<String, Object>) result.get('data');
            System.assertEquals('Approved', data.get('status'), 'Document should be Approved');
        }
    }

    @IsTest
    static void testPostDocumentDispute() {
        System.runAs(testUser) {
            NetworkEntity__c entity = [SELECT Id FROM NetworkEntity__c WHERE Name = 'API Client Corp' LIMIT 1];
            DeliveryTriggerControl.runAfterLogic = false;
            Id docId = DeliveryDocumentController.generateDocument(
                entity.Id, 'Invoice',
                Date.newInstance(2026, 3, 1), Date.newInstance(2026, 3, 31), null
            );
            DeliveryDocumentController.updateDocumentStatus(docId, 'Sent');
            DeliveryDocument__c doc = [SELECT PublicTokenTxt__c FROM DeliveryDocument__c WHERE Id = :docId];

            Map<String, Object> body = new Map<String, Object>{
                'token' => doc.PublicTokenTxt__c, 'reason' => 'Hours are incorrect'
            };
            RestRequest req = buildPostRequest('/services/apexrest/delivery/deliveryhub/v1/api/document-dispute', body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> result = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) result.get('data');
            System.assertEquals('Disputed', data.get('status'), 'Document should be Disputed');
        }
    }

    @IsTest
    static void testPostDocumentApproveMissingToken() {
        System.runAs(testUser) {
            Map<String, Object> body = new Map<String, Object>{ 'action' => 'approve' };
            RestRequest req = buildPostRequest('/services/apexrest/delivery/deliveryhub/v1/api/document-approve', body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(400, res.statusCode, 'Should return 400 for missing token');
        }
    }

    // ==========================================
    // PR 9 — LAYER 6 DEV-LOOP MIRROR ROUTES
    // ==========================================

    @IsTest
    static void testPostScratchOrgCreatesRecord() {
        System.runAs(testUser) {
            WorkItem__c wi = [SELECT Id, Name FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'API Active Item' LIMIT 1];
            Map<String, Object> body = new Map<String, Object>{
                'orgId' => '00DTDF000001abc',
                'branch' => 'feature/devloop-route',
                'loginUrl' => 'https://scratch.example.test/login?token=abc',
                'cciFlow' => 'dev_org',
                'workItemName' => wi.Name
            };
            RestRequest req = buildPostRequest('/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs', body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode, 'Scratch-org POST returns 201');
            Map<String, Object> parsed = parseResponse(res);
            System.assertEquals(true, parsed.get('success'), 'Success flag set');
            Map<String, Object> data = (Map<String, Object>) parsed.get('data');
            System.assertNotEquals(null, data.get('id'), 'Returned new id');
            // Flow 6 #2 closure — response envelope now includes the linked WI
            // id and the auto-create flag (false here — known WI matched by name).
            System.assertEquals(wi.Id, (Id) data.get('workItemId'), 'workItemId echoes linked WI');
            System.assertEquals(false, data.get('workItemAutoCreated'), 'No auto-create when name matched');

            List<ScratchOrgInstance__c> rows = [
                SELECT Id, OrgIdTxt__c, StatePk__c, WorkItemLookup__c
                FROM ScratchOrgInstance__c
                WHERE OrgIdTxt__c = '00DTDF000001abc'
            ];
            System.assertEquals(1, rows.size(), 'Row was inserted');
            System.assertEquals('Active', rows.get(0).StatePk__c, 'Default state is Active');
            System.assertEquals(wi.Id, rows.get(0).WorkItemLookup__c, 'WI lookup resolved by Name');
        }
    }

    /**
     * @description Flow 6 #2 — POST /scratch-orgs with a workItemName that
     *              does NOT match an existing WI, and autoCreateWorkItem=true:
     *              service inserts a stub WorkItem__c and links the scratch
     *              row to it. Response envelope echoes the new WI id and sets
     *              workItemAutoCreated=true.
     */
    @IsTest
    static void testPostScratchOrgUnknownAutoCreates() {
        System.runAs(testUser) {
            Integer wiBefore = [SELECT COUNT() FROM WorkItem__c];
            Map<String, Object> body = new Map<String, Object>{
                'orgId' => '00DTDF00000autoC',
                'branch' => 'feature/no-matching-wi',
                'loginUrl' => 'https://scratch.example.test/login?token=zzz',
                'cciFlow' => 'dev_org',
                'workItemName' => 'T-DOES-NOT-EXIST',
                'autoCreateWorkItem' => true
            };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs', body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode, 'Scratch-org POST returns 201');
            Map<String, Object> parsed = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) parsed.get('data');
            System.assertEquals(true, data.get('workItemAutoCreated'), 'Auto-create flag set');
            Id newWorkItemId = (Id) data.get('workItemId');
            System.assertNotEquals(null, newWorkItemId, 'workItemId returned');

            ScratchOrgInstance__c soi = [
                SELECT Id, WorkItemLookup__c
                FROM ScratchOrgInstance__c
                WHERE OrgIdTxt__c = '00DTDF00000autoC' LIMIT 1
            ];
            System.assertEquals(newWorkItemId, soi.WorkItemLookup__c,
                'Scratch links to the auto-created WI');

            Integer wiAfter = [SELECT COUNT() FROM WorkItem__c];
            System.assertEquals(wiBefore + 1, wiAfter,
                'Exactly one stub WI was created');
        }
    }

    /**
     * @description Flow 6 #2 — POST /scratch-orgs with unknown workItemName
     *              AND autoCreateWorkItem omitted (default false): scratch
     *              row is still created but unlinked. Preserves the original
     *              PR #804 behavior for callers that haven't opted in.
     */
    @IsTest
    static void testPostScratchOrgUnknownNoAutoUnlinked() {
        System.runAs(testUser) {
            Integer wiBefore = [SELECT COUNT() FROM WorkItem__c];
            Map<String, Object> body = new Map<String, Object>{
                'orgId' => '00DTDF00000noAuto',
                'branch' => 'feature/no-match-no-flag',
                'workItemName' => 'T-DOES-NOT-EXIST'
                // autoCreateWorkItem intentionally omitted
            };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs', body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode, 'Scratch-org POST returns 201');
            Map<String, Object> parsed = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) parsed.get('data');
            System.assertEquals(false, data.get('workItemAutoCreated'),
                'Auto-create flag false when not opted in');
            System.assertEquals(null, data.get('workItemId'),
                'workItemId null when no link');

            ScratchOrgInstance__c soi = [
                SELECT Id, WorkItemLookup__c
                FROM ScratchOrgInstance__c
                WHERE OrgIdTxt__c = '00DTDF00000noAuto' LIMIT 1
            ];
            System.assertEquals(null, soi.WorkItemLookup__c,
                'Scratch row unlinked (existing PR #804 behavior preserved)');

            Integer wiAfter = [SELECT COUNT() FROM WorkItem__c];
            System.assertEquals(wiBefore, wiAfter,
                'No stub WI created when flag absent');
        }
    }

    /**
     * @description Flow 6 #2 — verifies the auto-created stub WI has the
     *              correct defaults: StatusPk__c='New' (intake state per
     *              [[status-new-is-intake-state]]), StageNamePk__c='Backlog',
     *              DeveloperLookup__c=running user, BranchTxt__c populated
     *              from the request body, BriefDescriptionTxt__c contains
     *              the originating branch name.
     */
    @IsTest
    static void testPostScratchOrgAutoStubDefaults() {
        System.runAs(testUser) {
            Map<String, Object> body = new Map<String, Object>{
                'orgId' => '00DTDF00000stub',
                'branch' => 'feature/stub-defaults-check',
                'workItemName' => 'T-NOT-PRESENT-9999',
                'autoCreateWorkItem' => true
            };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs', body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode, 'POST returns 201');
            Map<String, Object> data = (Map<String, Object>) parseResponse(res).get('data');
            Id stubId = (Id) data.get('workItemId');
            System.assertNotEquals(null, stubId, 'Stub WI id returned');

            WorkItem__c stub = [
                SELECT Id, StatusPk__c, StageNamePk__c, DeveloperLookup__c,
                       BranchTxt__c, BriefDescriptionTxt__c, SortOrderNumber__c
                FROM WorkItem__c WHERE Id = :stubId LIMIT 1
            ];
            System.assertEquals('New', stub.StatusPk__c,
                'Stub ships as intake state New (do NOT normalize)');
            System.assertEquals('Backlog', stub.StageNamePk__c,
                'Stub lands on the board at Backlog');
            System.assertEquals(UserInfo.getUserId(), stub.DeveloperLookup__c,
                'DeveloperLookup__c = endpoint caller');
            System.assertEquals('feature/stub-defaults-check', stub.BranchTxt__c,
                'BranchTxt__c populated from request body');
            System.assert(
                stub.BriefDescriptionTxt__c != null
                && stub.BriefDescriptionTxt__c.contains('feature/stub-defaults-check'),
                'Brief description references originating branch'
            );
            System.assertEquals(9999, (Integer) stub.SortOrderNumber__c,
                'Stub sorts to the bottom of the board');
        }
    }

    @IsTest
    static void testPatchScratchOrgUpdatesState() {
        System.runAs(testUser) {
            ScratchOrgInstance__c soi = TestDataFactory.createScratchOrgInstance(new Map<String, Object>{
                'StatePk__c' => 'Active'
            });
            Map<String, Object> body = new Map<String, Object>{ 'state' => 'Deleted' };
            RestRequest req = buildPatchRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs/' + soi.Id, body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePatch();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'PATCH returns 200');
            ScratchOrgInstance__c reloaded = [
                SELECT StatePk__c, LastSyncDateTime__c
                FROM ScratchOrgInstance__c WHERE Id = :soi.Id
            ];
            System.assertEquals('Deleted', reloaded.StatePk__c, 'State updated');
            System.assertNotEquals(null, reloaded.LastSyncDateTime__c, 'Sync stamp set');
        }
    }

    // ==========================================
    // HELPERS
    // ==========================================

    private static RestRequest buildGetRequest(String uri) {
        RestRequest req = new RestRequest();
        req.requestURI = uri;
        req.httpMethod = 'GET';
        return req;
    }

    private static RestRequest buildPostRequest(String uri, Map<String, Object> body) {
        RestRequest req = new RestRequest();
        req.requestURI = uri;
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf(JSON.serialize(body));
        return req;
    }

    private static RestRequest buildPatchRequest(String uri, Map<String, Object> body) {
        RestRequest req = new RestRequest();
        req.requestURI = uri;
        req.httpMethod = 'PATCH';
        req.requestBody = Blob.valueOf(JSON.serialize(body));
        return req;
    }

    private static Map<String, Object> parseResponse(RestResponse res) {
        return (Map<String, Object>) JSON.deserializeUntyped(res.responseBody.toString());
    }

    private static void assertErrorResponse(RestResponse res, String expectedMessage) {
        Map<String, Object> body = parseResponse(res);
        System.assertEquals(false, body.get('success'), 'Should not be successful');
        String error = (String) body.get('error');
        System.assert(error.contains(expectedMessage), 'Error should contain: ' + expectedMessage + ', got: ' + error);
    }

    // ==========================================
    // FEATURE COCKPIT — PR 8 ROUTES
    // ==========================================

    /**
     * @description POST /features/{name}/toggle creates a Pending request +
     *              at least the root approval row.
     */
    @IsTest
    static void testPostFeatureToggleSubmitsRequest() {
        System.runAs(testUser) {
            Feature__c feat = TestDataFactory.createFeature(new Map<String, Object>{
                'EnabledDateTime__c' => null,
                'DisabledDateTime__c' => Datetime.now()
            });

            Map<String, Object> body = new Map<String, Object>{
                'action' => 'Enable',
                'reason' => 'API toggle test'
            };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/features/' + feat.Name + '/toggle',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(201, res.statusCode, 'Should return 201 Created');
            Map<String, Object> responseBody = parseResponse(res);
            System.assertEquals(true, responseBody.get('success'), 'success=true');
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            System.assertNotEquals(null, data.get('requestId'), 'requestId returned');
            System.assertEquals('Pending', data.get('status'), 'status=Pending');

            Id requestId = (Id) data.get('requestId');
            FeatureToggleRequest__c persisted = [
                SELECT StatusPk__c, ActionPk__c, FeatureLookup__c
                FROM FeatureToggleRequest__c WHERE Id = :requestId
            ];
            System.assertEquals('Pending', persisted.StatusPk__c, 'persisted Pending');
            System.assertEquals('Enable', persisted.ActionPk__c, 'persisted action');
            System.assertEquals(feat.Id, persisted.FeatureLookup__c, 'feature linked');

            Integer approvalCount = [
                SELECT COUNT() FROM FeatureToggleApproval__c WHERE RequestLookup__c = :requestId
            ];
            System.assertEquals(1, approvalCount, 'root approval row created');
        }
    }

    /**
     * @description POST /features/{name}/toggle rejects an invalid action.
     */
    @IsTest
    static void testPostFeatureToggleInvalidAction() {
        System.runAs(testUser) {
            Feature__c feat = TestDataFactory.createFeature(null);
            Map<String, Object> body = new Map<String, Object>{
                'action' => 'Bogus'
            };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/features/' + feat.Name + '/toggle',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(400, res.statusCode, 'invalid action returns 400');
        }
    }

    /**
     * @description POST /features/{name}/toggle returns 404 when feature
     *              not found.
     */
    @IsTest
    static void testPostFeatureToggleUnknownFeature() {
        System.runAs(testUser) {
            Map<String, Object> body = new Map<String, Object>{ 'action' => 'Enable' };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/features/Nonexistent_Feature_xyz/toggle',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(404, res.statusCode, 'unknown feature returns 404');
        }
    }

    /**
     * @description GET /feature-toggle-requests returns the seeded request,
     *              optionally filtered by status.
     */
    @IsTest
    static void testGetFeatureToggleRequests() {
        System.runAs(testUser) {
            Feature__c feat = TestDataFactory.createFeature(null);
            FeatureToggleRequest__c seed = TestDataFactory.newFeatureToggleRequest(feat.Id);

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/feature-toggle-requests');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addParameter('status', 'Pending');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'should return 200');
            Map<String, Object> body = parseResponse(res);
            // Pagination envelope (audit fix 3) — list is nested under `data.data`.
            Map<String, Object> envelope = (Map<String, Object>) body.get('data');
            List<Object> data = (List<Object>) envelope.get('data');
            Boolean foundSeed = false;
            for (Object entry : data) {
                Map<String, Object> row = (Map<String, Object>) entry;
                if (row.get('id') == seed.Id) {
                    foundSeed = true;
                    System.assertEquals('Pending', row.get('status'), 'status filter respected');
                    System.assertEquals('Enable', row.get('action'), 'action surfaced');
                }
            }
            System.assert(foundSeed, 'seeded request should appear in results');
        }
    }

    /**
     * @description POST /feature-toggle-approvals/{id}/grant flips a single
     *              required approval to Approved + applies the request.
     */
    @IsTest
    static void testPostFeatureApprovalGrant() {
        System.runAs(testUser) {
            Feature__c feat = TestDataFactory.createFeature(new Map<String, Object>{
                'EnabledDateTime__c' => null,
                'DisabledDateTime__c' => Datetime.now()
            });
            Id requestId = DeliveryFeatureApprovalService.submit(feat.Id, 'Enable', null);
            FeatureToggleApproval__c approval = [
                SELECT Id FROM FeatureToggleApproval__c WHERE RequestLookup__c = :requestId LIMIT 1
            ];
            // Caller-is-approver guard (security-review-2026-05-21 §7).
            approval.ApproverUserLookup__c = UserInfo.getUserId();
            update approval;

            Map<String, Object> body = new Map<String, Object>{ 'note' => 'looks good' };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/feature-toggle-approvals/' + approval.Id + '/grant',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'should return 200');
            Map<String, Object> responseBody = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            System.assertEquals('Approved', data.get('status'), 'approval marked Approved');
            System.assertEquals('Applied', data.get('requestStatus'),
                'request applied since only one required row');
        }
    }

    /**
     * @description POST /feature-toggle-approvals/{id}/reject flips the
     *              approval Rejected and the request Rejected.
     */
    @IsTest
    static void testPostFeatureApprovalReject() {
        System.runAs(testUser) {
            Feature__c feat = TestDataFactory.createFeature(new Map<String, Object>{
                'EnabledDateTime__c' => null,
                'DisabledDateTime__c' => Datetime.now()
            });
            Id requestId = DeliveryFeatureApprovalService.submit(feat.Id, 'Enable', null);
            FeatureToggleApproval__c approval = [
                SELECT Id FROM FeatureToggleApproval__c WHERE RequestLookup__c = :requestId LIMIT 1
            ];
            // Caller-is-approver guard (security-review-2026-05-21 §7).
            approval.ApproverUserLookup__c = UserInfo.getUserId();
            update approval;

            Map<String, Object> body = new Map<String, Object>{ 'note' => 'risky' };
            RestRequest req = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/feature-toggle-approvals/' + approval.Id + '/reject',
                body
            );
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'should return 200');
            Map<String, Object> responseBody = parseResponse(res);
            Map<String, Object> data = (Map<String, Object>) responseBody.get('data');
            System.assertEquals('Rejected', data.get('status'), 'approval rejected');
            System.assertEquals('Rejected', data.get('requestStatus'),
                'request marked Rejected on single dissent');
        }
    }

    // ==========================================
    // GET WATCHER-HEALTH (entity-scoped slice of the org-wide digest)
    // ==========================================

    /**
     * @description With no WatcherDigest__c row yet, the endpoint degrades to a
     *              200 "Unknown" snapshot rather than erroring.
     */
    @IsTest
    static void testGetWatcherHealthNoDigest() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/watcher-health');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200 even with no digest');
            Map<String, Object> data = (Map<String, Object>) parseResponse(res).get('data');
            System.assertEquals('Unknown', data.get('overallStatus'), 'No digest -> Unknown');
            System.assertEquals(0, (Integer) data.get('flaggedWorkItemCount'), 'No flagged WIs');
            System.assertEquals(null, data.get('lastRunAt'), 'No run timestamp');
        }
    }

    /**
     * @description The org-wide digest flags one of THIS entity's work items and
     *              one belonging to another tenant. Only the caller's own item
     *              must surface, and overallStatus must be Attention.
     */
    @IsTest
    static void testGetWatcherHealthScopedToEntity() {
        System.runAs(testUser) {
            WorkItem__c mine = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'API Active Item' LIMIT 1];
            WorkItem__c theirs = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Other Corp Item' LIMIT 1];
            insert new WatcherDigest__c(
                RunDateTime__c = Datetime.now(),
                StatusPk__c = 'Success',
                FlaggedWorkItemIdsTxt__c = mine.Id + ',' + theirs.Id
            );

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/watcher-health');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode);
            Map<String, Object> data = (Map<String, Object>) parseResponse(res).get('data');
            System.assertEquals('Attention', data.get('overallStatus'), 'My flagged item -> Attention');
            System.assertEquals(1, (Integer) data.get('flaggedWorkItemCount'),
                'Only MY flagged item is counted, not the other tenant\'s');
            List<Object> items = (List<Object>) data.get('flaggedWorkItems');
            System.assertEquals(1, items.size(), 'Exactly one item returned');
            Map<String, Object> item = (Map<String, Object>) items.get(0);
            System.assertEquals(String.valueOf(mine.Id), (String) item.get('id'), 'Returned item is mine');
        }
    }

    /**
     * @description When the digest flags only another tenant's records, this
     *              entity sees a clean Healthy snapshot with zero counts.
     */
    @IsTest
    static void testGetWatcherHealthHealthyWhenNoneOfMine() {
        System.runAs(testUser) {
            WorkItem__c theirs = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Other Corp Item' LIMIT 1];
            insert new WatcherDigest__c(
                RunDateTime__c = Datetime.now(),
                StatusPk__c = 'Success',
                FlaggedWorkItemIdsTxt__c = String.valueOf(theirs.Id)
            );

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/watcher-health');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            Map<String, Object> data = (Map<String, Object>) parseResponse(res).get('data');
            System.assertEquals('Healthy', data.get('overallStatus'),
                'Another tenant flagged, none of mine -> Healthy');
            System.assertEquals(0, (Integer) data.get('flaggedWorkItemCount'));
        }
    }

    // ==========================================
    // GET ONBOARDING-PROGRESS (subject-scoped via X-Portal-User)
    // ==========================================

    /**
     * @description Without an X-Portal-User header the endpoint can't identify a
     *              subject, so it returns 400 rather than guessing.
     */
    @IsTest
    static void testGetOnboardingProgressMissingHeader() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/onboarding-progress');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(400, res.statusCode, 'Missing X-Portal-User -> 400');
            assertErrorResponse(res, 'X-Portal-User header is required');
        }
    }

    /**
     * @description An email that resolves to no active User degrades to an empty
     *              200 list — a portal whose users aren't provisioned yet.
     */
    @IsTest
    static void testGetOnboardingProgressUnknownEmail() {
        System.runAs(testUser) {
            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/onboarding-progress');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addHeader('X-Portal-User', 'nobody-matches-this@example.invalid');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Unknown email degrades to empty 200');
            List<Object> data = (List<Object>) parseResponse(res).get('data');
            System.assertEquals(0, data.size(), 'No progress for an unmatched email');
        }
    }

    /**
     * @description Returns the subject user's progress row; isComplete reflects
     *              CompletedDateTime__c, lessonsCompletedCount reflects the JSON
     *              payload, and quizScore is deliberately absent (PII).
     */
    @IsTest
    static void testGetOnboardingProgressReturnsRows() {
        System.runAs(testUser) {
            User me = [SELECT Username FROM User WHERE Id = :UserInfo.getUserId() LIMIT 1];
            TestDataFactory.newOnboardingProgress(new Map<String, Object>{
                'TrackTxt__c' => 'API_Test_Track',
                'CompletedDateTime__c' => Datetime.now(),
                'QuizScoreNumber__c' => 9,
                'LessonsCompletedJsonTxt__c' => JSON.serialize(new List<Object>{
                    new Map<String, Object>{ 'lesson' => 'L1', 'completedAt' => '2026-05-27T00:00:00.000Z' },
                    new Map<String, Object>{ 'lesson' => 'L2', 'completedAt' => '2026-05-27T00:00:00.000Z' }
                })
            });

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/onboarding-progress');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addHeader('X-Portal-User', me.Username);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode);
            List<Object> data = (List<Object>) parseResponse(res).get('data');
            System.assertEquals(1, data.size(), 'One progress row for this user');
            Map<String, Object> row = (Map<String, Object>) data.get(0);
            System.assertEquals('API_Test_Track', row.get('track'), 'Track echoed');
            System.assertEquals(true, row.get('isComplete'), 'CompletedDateTime -> isComplete');
            System.assertEquals(2, (Integer) row.get('lessonsCompletedCount'), 'Two lessons counted');
            System.assertEquals(false, row.containsKey('quizScore'),
                'Quiz score must NOT be exposed (PII minimisation)');
        }
    }

    /**
     * @description ?track=<name> narrows the result to the one matching track.
     */
    @IsTest
    static void testGetOnboardingProgressTrackFilter() {
        System.runAs(testUser) {
            User me = [SELECT Username FROM User WHERE Id = :UserInfo.getUserId() LIMIT 1];
            TestDataFactory.newOnboardingProgress(new Map<String, Object>{ 'TrackTxt__c' => 'Track_A' });
            TestDataFactory.newOnboardingProgress(new Map<String, Object>{ 'TrackTxt__c' => 'Track_B' });

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/onboarding-progress');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            req.addHeader('X-Portal-User', me.Username);
            req.addParameter('track', 'Track_B');
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            List<Object> data = (List<Object>) parseResponse(res).get('data');
            System.assertEquals(1, data.size(), 'Track filter returns only the matching track');
            Map<String, Object> row = (Map<String, Object>) data.get(0);
            System.assertEquals('Track_B', row.get('track'), 'Filtered to Track_B');
        }
    }

    // ==========================================
    // REST API HARDENING — 2026-05-21 AUDIT FIXES
    // ==========================================

    /**
     * @description Audit fix 1 — PATCH /scratch-orgs/{id} now runs the same
     *              rate-limit gate as GET/POST. Pre-fix the PATCH path was
     *              ungated, so a valid X-Api-Key could mutate state
     *              indefinitely. Setting the limit to 1 + pre-recording a
     *              request exhausts the bucket, forcing the second PATCH to
     *              return 429.
     */
    @IsTest
    static void testPatchScratchOrgRateLimited() {
        System.runAs(testUser) {
            // Opt-in: configure the limit at 1/hour and pre-record one hit so
            // the next call trips the gate.
            DeliveryHubSettings__c rl = DeliveryHubSettings__c.getOrgDefaults();
            if (rl == null) { rl = new DeliveryHubSettings__c(); }
            rl.PublicApiRateLimitNumber__c = 1;
            upsert rl;

            NetworkEntity__c entity = [SELECT Id FROM NetworkEntity__c WHERE Name = 'API Client Corp' LIMIT 1];
            DeliveryRateLimitService.recordRequest(entity.Id, 'PublicAPI');

            ScratchOrgInstance__c soi = TestDataFactory.createScratchOrgInstance(new Map<String, Object>{
                'StatePk__c' => 'Active'
            });
            Map<String, Object> body = new Map<String, Object>{ 'state' => 'Deleted' };
            RestRequest req = buildPatchRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs/' + soi.Id, body);
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handlePatch();
            Test.stopTest();

            System.assertEquals(429, res.statusCode, 'PATCH should be rate-limited');
            System.assertEquals('3600', res.headers.get('Retry-After'), 'Retry-After header set');

            // State must not have flipped since the gate fired before patchScratchOrg.
            ScratchOrgInstance__c reloaded = [SELECT StatePk__c FROM ScratchOrgInstance__c WHERE Id = :soi.Id];
            System.assertEquals('Active', reloaded.StatePk__c, 'State not mutated when rate-limited');
        }
    }

    /**
     * @description Audit fix 2 — duplicate POST /features/{name}/toggle for
     *              the same (feature, action) returns the existing Pending
     *              request id, never a freshly-inserted row. Closes the
     *              network-retry duplicate-row hole.
     */
    @IsTest
    static void testPostFeatureToggleIdempotent() {
        System.runAs(testUser) {
            Feature__c feat = TestDataFactory.createFeature(new Map<String, Object>{
                'EnabledDateTime__c' => null,
                'DisabledDateTime__c' => Datetime.now()
            });

            Map<String, Object> body = new Map<String, Object>{
                'action' => 'Enable',
                'reason' => 'first submission'
            };

            // First submission — creates the Pending row.
            RestRequest req1 = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/features/' + feat.Name + '/toggle',
                body
            );
            req1.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res1 = new RestResponse();
            RestContext.request = req1;
            RestContext.response = res1;

            Test.startTest();
            DeliveryPublicApiService.handlePost();

            System.assertEquals(201, res1.statusCode, 'First submission returns 201 Created');
            Map<String, Object> data1 = (Map<String, Object>) parseResponse(res1).get('data');
            Id firstRequestId = (Id) data1.get('requestId');

            // Second submission (same feature + action) — must NOT create a new row.
            RestRequest req2 = buildPostRequest(
                '/services/apexrest/delivery/deliveryhub/v1/api/features/' + feat.Name + '/toggle',
                new Map<String, Object>{ 'action' => 'Enable', 'reason' => 'duplicate retry' }
            );
            req2.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res2 = new RestResponse();
            RestContext.request = req2;
            RestContext.response = res2;

            DeliveryPublicApiService.handlePost();
            Test.stopTest();

            System.assertEquals(200, res2.statusCode, 'Duplicate returns 200 (not 201)');
            Map<String, Object> data2 = (Map<String, Object>) parseResponse(res2).get('data');
            System.assertEquals(firstRequestId, (Id) data2.get('requestId'),
                'Duplicate must return the same requestId — no new row');

            Integer rowCount = [
                SELECT COUNT() FROM FeatureToggleRequest__c
                WHERE FeatureLookup__c = :feat.Id AND ActionPk__c = 'Enable'
            ];
            System.assertEquals(1, rowCount, 'Only one FeatureToggleRequest__c row exists');
        }
    }

    /**
     * @description Audit fix 3 — GET /feature-toggle-requests now wraps the
     *              list in a pagination envelope with `data`, `offset`,
     *              `pageSize`, and `hasMore` so clients can drive a
     *              next-page button without a separate count call.
     */
    @IsTest
    static void testGetFeatureToggleRequestsPaginationEnvelope() {
        System.runAs(testUser) {
            Feature__c feat = TestDataFactory.createFeature(null);
            TestDataFactory.newFeatureToggleRequest(feat.Id);

            RestRequest req = buildGetRequest('/services/apexrest/delivery/deliveryhub/v1/api/feature-toggle-requests');
            req.addHeader('X-Api-Key', TEST_API_KEY);
            RestResponse res = new RestResponse();
            RestContext.request = req;
            RestContext.response = res;

            Test.startTest();
            DeliveryPublicApiService.handleGet();
            Test.stopTest();

            System.assertEquals(200, res.statusCode, 'Should return 200');
            Map<String, Object> body = parseResponse(res);
            Map<String, Object> envelope = (Map<String, Object>) body.get('data');

            System.assert(envelope.containsKey('data'),
                'Envelope must include `data`');
            System.assert(envelope.containsKey('offset'),
                'Envelope must include `offset`');
            System.assert(envelope.containsKey('pageSize'),
                'Envelope must include `pageSize`');
            System.assert(envelope.containsKey('hasMore'),
                'Envelope must include `hasMore`');

            System.assertEquals(0, (Integer) envelope.get('offset'),
                'Offset defaults to 0 when no pageOffset param');
            System.assertEquals(50, (Integer) envelope.get('pageSize'),
                'Page size matches LIMIT');
            System.assertEquals(false, (Boolean) envelope.get('hasMore'),
                'Single seeded row → hasMore=false');

            List<Object> data = (List<Object>) envelope.get('data');
            System.assert(data.size() >= 1, 'Seeded request returned in envelope.data');
        }
    }

    /** @description A key approves its own client's hours only, and header names may come in small letters. */
    @IsTest
    static void testHoursOfAnotherClientAreRefused() {
        System.runAs(testUser) {
            WorkLog__c wl = [SELECT Id, WorkItemLookup__c FROM WorkLog__c WHERE StatusPk__c = 'Draft' LIMIT 1];
            NetworkEntity__c other = new NetworkEntity__c(Name = 'Acme Florist', EntityTypePk__c = 'Client', StatusPk__c = 'Active');
            insert other;
            update new WorkItem__c(Id = wl.WorkItemLookup__c, ClientNetworkEntityLookup__c = other.Id);
            RestRequest req = buildPostRequest('/services/apexrest/delivery/deliveryhub/v1/api/approve-worklogs',
                new Map<String, Object>{ 'workLogIds' => new List<String>{ wl.Id } });
            req.addHeader('x-api-key', TEST_API_KEY);
            RestContext.request = req;
            RestContext.response = new RestResponse();
            Test.startTest();
            DeliveryPublicApiService.handlePost();
            Test.stopTest();
            System.assertEquals(403, RestContext.response.statusCode, 'the key was read, and the hours are not theirs');
            System.assertEquals('Draft', [SELECT StatusPk__c FROM WorkLog__c WHERE Id = :wl.Id].StatusPk__c, 'unchanged');
        }
    }
}
