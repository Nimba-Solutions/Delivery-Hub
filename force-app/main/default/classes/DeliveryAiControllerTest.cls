/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Test class for DeliveryAiController.
 *              Covers draftStatusUpdate (7 cases), suggestAcceptanceCriteria (2 cases),
 *              draftBoardSummary (2 cases), and draftReleaseNotes (2 cases).
 * @author Cloud Nimbus LLC
 */
@IsTest
private class DeliveryAiControllerTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    // ── Helpers ──────────────────────────────────────────────────────────────

    private static DeliveryHubSettings__c createSettings(Boolean aiEnabled, String apiKey) {
        DeliveryHubSettings__c s = new DeliveryHubSettings__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            EnableAISuggestionsDateTime__c = aiEnabled ? Datetime.now() : null,
            OpenAIApiKeyTxt__c = apiKey,
            OpenAIModelTxt__c = 'gpt-3.5-turbo'
        );
        insert s;
        return s;
    }

    private static WorkItem__c createWorkItem() {
        WorkItem__c t = new WorkItem__c(
            BriefDescriptionTxt__c = 'Add dark mode to the dashboard',
            StageNamePk__c = 'In Development',
            PriorityPk__c = 'High',
            EstimatedHoursNumber__c = 8,
            ActivatedDateTime__c = Datetime.now()
        );
        insert t;
        return t;
    }

    private static String successBody() {
        return '{\"choices\":[{\"message\":{\"content\":\"Work on this workItem is progressing well. '
             + 'The team is currently in active development and on track for UAT next week.\"}}]}';
    }

    // ── Tests ─────────────────────────────────────────────────────────────────

    /**
     * @description Happy path: AI enabled, key present, workItem exists,
     *              OpenAI returns a valid choice. Should return the draft text.
     */
    @IsTest
    static void testDraftStatusUpdateSuccess() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            WorkItem__c workItem = createWorkItem();
            Test.setMock(HttpCalloutMock.class, new OpenAIMock(200, 'OK', successBody()));

            Test.startTest();
            String result = DeliveryAiController.draftStatusUpdate(workItem.Id);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Result should not be null on success.');
            System.assert(result.length() > 10, 'Result should contain meaningful text.');
        }
    }

    /**
     * @description AI suggestions toggle is disabled — should throw before making any callout.
     */
    @IsTest
    static void testDraftStatusUpdateAiDisabled() {
        System.runAs(testUser) {
            createSettings(false, 'sk-test-key-123');
            WorkItem__c workItem = createWorkItem();

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftStatusUpdate(workItem.Id);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw AuraHandledException when AI is disabled.');
        }
    }

    /**
     * @description AI is enabled but the API key is blank — should throw before callout.
     */
    @IsTest
    static void testDraftStatusUpdateNoApiKey() {
        System.runAs(testUser) {
            createSettings(true, '');
            WorkItem__c workItem = createWorkItem();

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftStatusUpdate(workItem.Id);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw AuraHandledException when API key is blank.');
        }
    }

    /**
     * @description No DeliveryHubSettings__c record exists — getOrgDefaults returns
     *              a record with null fields, so AI is treated as disabled.
     */
    @IsTest
    static void testDraftStatusUpdateNoSettingsRecord() {
        System.runAs(testUser) {
            WorkItem__c workItem = createWorkItem();

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftStatusUpdate(workItem.Id);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw AuraHandledException when no settings record exists.');
        }
    }

    /**
     * @description Work Item is inserted then deleted so the Id is valid in format but
     *              the record no longer exists. Controller should throw 'Work item not found.''
     */
    @IsTest
    static void testDraftStatusUpdateWorkItemNotFound() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            WorkItem__c workItem = createWorkItem();
            Id workItemId = workItem.Id;
            delete workItem;

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftStatusUpdate(workItemId);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw AuraHandledException when workItem does not exist.');
        }
    }

    /**
     * @description OpenAI returns a 401 Unauthorized — should throw AuraHandledException
     *              with an error message referencing the status code.
     */
    @IsTest
    static void testDraftStatusUpdateApiError() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            WorkItem__c workItem = createWorkItem();
            Test.setMock(HttpCalloutMock.class,
                new OpenAIMock(401, 'Unauthorized', '{\"error\":{\"message\":\"Invalid API key.\"}}'));

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftStatusUpdate(workItem.Id);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw AuraHandledException on non-200 OpenAI response.');
        }
    }

    /**
     * @description OpenAI returns 200 but with an empty choices array — should throw.
     */
    @IsTest
    static void testDraftStatusUpdateEmptyChoices() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            WorkItem__c workItem = createWorkItem();
            Test.setMock(HttpCalloutMock.class, new OpenAIMock(200, 'OK', '{\"choices\":[]}'));

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftStatusUpdate(workItem.Id);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw AuraHandledException when choices array is empty.');
        }
    }

    /**
     * @description suggestAcceptanceCriteria: AI enabled, valid workItem — returns suggestion.
     */
    @IsTest
    static void testSuggestAcceptanceCriteriaSuccess() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            WorkItem__c workItem = createWorkItem();
            String body = '{"choices":[{"message":{"content":"- The dashboard supports dark mode\\n- Toggle persists on refresh"}}]}';
            Test.setMock(HttpCalloutMock.class, new OpenAIMock(200, 'OK', body));

            Test.startTest();
            String result = DeliveryAiController.suggestAcceptanceCriteria(workItem.Id);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Result should not be null.');
            System.assert(result.length() > 5, 'Result should contain criteria text.');
        }
    }

    /**
     * @description suggestAcceptanceCriteria: workItem deleted — should throw.
     */
    @IsTest
    static void testSuggestAcceptanceCriteriaWorkItemNotFound() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            WorkItem__c workItem = createWorkItem();
            Id workItemId = workItem.Id;
            delete workItem;

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.suggestAcceptanceCriteria(workItemId);
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw when workItem does not exist.');
        }
    }

    /**
     * @description draftBoardSummary: active workItems exist — returns summary text.
     */
    @IsTest
    static void testDraftBoardSummarySuccess() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            createWorkItem();
            String body = '{"choices":[{"message":{"content":"The team is making great progress this week."}}]}';
            Test.setMock(HttpCalloutMock.class, new OpenAIMock(200, 'OK', body));

            Test.startTest();
            String result = DeliveryAiController.draftBoardSummary();
            Test.stopTest();

            System.assertNotEquals(null, result, 'Result should not be null.');
            System.assert(result.length() > 5, 'Result should contain summary text.');
        }
    }

    /** @description A client's summary is made from that client's work only. */
    @IsTest
    static void testBoardSummaryForOneClient() {
        createSettings(true, 'sk-test-key-123');
        NetworkEntity__c mine = new NetworkEntity__c(Name = 'Acme Bakery', EntityTypePk__c = 'Client', StatusPk__c = 'Active');
        NetworkEntity__c other = new NetworkEntity__c(Name = 'Acme Florist', EntityTypePk__c = 'Client', StatusPk__c = 'Active');
        insert new List<NetworkEntity__c>{ mine, other };
        insert new List<WorkItem__c>{
            new WorkItem__c(BriefDescriptionTxt__c = 'Order form', StageNamePk__c = 'In Development',
                ActivatedDateTime__c = Datetime.now(), ClientNetworkEntityLookup__c = mine.Id),
            new WorkItem__c(BriefDescriptionTxt__c = 'Wedding page', StageNamePk__c = 'In Development',
                ActivatedDateTime__c = Datetime.now(), ClientNetworkEntityLookup__c = other.Id)
        };
        SentMock sent = new SentMock();
        Test.setMock(HttpCalloutMock.class, sent);
        Test.startTest();
        DeliveryAiController.draftBoardSummaryForRest(mine.Id);
        Test.stopTest();
        System.assert(sent.body.contains('Order form'), 'their own work');
        System.assert(!sent.body.contains('Wedding page'), 'never another client\'s');
    }

    /** @description Keeps what was sent, so a test can read it. */
    private class SentMock implements HttpCalloutMock {
        private String body;
        /** @description Answers any call. @param req The request. @return A valid answer. */
        public HttpResponse respond(HttpRequest req) {
            body = req.getBody();
            HttpResponse res = new HttpResponse();
            res.setStatusCode(200);
            res.setBody(successBody());
            return res;
        }
    }

    /**
     * @description draftBoardSummary: no active workItems — should throw.
     */
    @IsTest
    static void testDraftBoardSummaryNoWorkItems() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftBoardSummary();
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw when no active workItems exist.');
        }
    }

    /**
     * @description draftReleaseNotes: workItems completed in last 30 days — returns notes.
     */
    @IsTest
    static void testDraftReleaseNotesSuccess() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');
            WorkItem__c workItem = new WorkItem__c(
                BriefDescriptionTxt__c = 'Export workItems to CSV',
                StageNamePk__c = 'Done',
                PriorityPk__c = 'High'
            );
            insert workItem;
            String body = '{"choices":[{"message":{"content":"This release includes the following improvements:\\n- Export to CSV is now available."}}]}';
            Test.setMock(HttpCalloutMock.class, new OpenAIMock(200, 'OK', body));

            Test.startTest();
            String result = DeliveryAiController.draftReleaseNotes();
            Test.stopTest();

            System.assertNotEquals(null, result, 'Result should not be null.');
            System.assert(result.length() > 5, 'Result should contain release notes text.');
        }
    }

    /**
     * @description draftReleaseNotes: no recently completed workItems — should throw.
     */
    @IsTest
    static void testDraftReleaseNotesNoWorkItems() {
        System.runAs(testUser) {
            createSettings(true, 'sk-test-key-123');

            Boolean threw = false;
            Test.startTest();
            try {
                DeliveryAiController.draftReleaseNotes();
            } catch (AuraHandledException e) {
                threw = true;
            }
            Test.stopTest();

            System.assert(threw, 'Should throw when no recently completed workItems exist.');
        }
    }

    // ── Mock ─────────────────────────────────────────────────────────────────

    private class OpenAIMock implements HttpCalloutMock {
        private Integer statusCode;
        private String status;
        private String body;

        /**
         * @description Constructs a mock HTTP response for OpenAI callout tests.
         * @param statusCode The HTTP status code to return.
         * @param status     The HTTP status string (e.g. 'OK', 'Unauthorized').
         * @param body       The response body JSON string.
         */
        public OpenAIMock(Integer statusCode, String status, String body) {
            this.statusCode = statusCode;
            this.status     = status;
            this.body       = body;
        }

        /**
         * @description Returns a pre-configured HttpResponse for any inbound request,
         *              asserting that the request targets the OpenAI API via POST.
         * @param req The outbound HttpRequest being intercepted.
         * @return HttpResponse The configured mock response.
         */
        public HttpResponse respond(HttpRequest req) {
            System.assertEquals('POST', req.getMethod(), 'AI callout should be a POST.');
            System.assert(req.getEndpoint().contains('openai.com'), 'Should target the OpenAI API.');

            HttpResponse res = new HttpResponse();
            res.setHeader('Content-Type', 'application/json');
            res.setBody(this.body);
            res.setStatusCode(this.statusCode);
            res.setStatus(this.status);
            return res;
        }
    }
}
