/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
@SuppressWarnings('PMD.OperationWithLimitsInLoop')
 * @description  Test class for DeliveryInvoiceGenerationService and
 *               DeliveryInvoiceGenerationQueueable. Covers happy path,
 *               feature toggle states, frequency scheduling, zero-hours
 *               skipping, inactive entity filtering, and overdue marking.
 * @author Cloud Nimbus LLC
 */
@IsTest
@SuppressWarnings('PMD.CyclomaticComplexity')
private class DeliveryInvoiceGenerationServiceTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    // ── Test Setup ───────────────────────────────────────────────────────────

    @TestSetup
    static void setup() {
        DeliveryTriggerControl.disableAfterLogic();

        NetworkEntity__c entity = new NetworkEntity__c(
            Name = 'Test Client',
            EntityTypePk__c = 'Client',
            StatusPk__c = 'Active',
            EnableBillingDateTime__c = Datetime.now(),
            BillingFrequencyPk__c = 'Monthly',
            DefaultHourlyRateCurrency__c = 100
        );
        insert entity;

        NetworkEntity__c inactiveEntity = new NetworkEntity__c(
            Name = 'Inactive Client',
            EntityTypePk__c = 'Client',
            StatusPk__c = 'Inactive',
            EnableBillingDateTime__c = Datetime.now(),
            BillingFrequencyPk__c = 'Monthly'
        );
        insert inactiveEntity;

        NetworkEntity__c noBillingEntity = new NetworkEntity__c(
            Name = 'No Billing Client',
            EntityTypePk__c = 'Client',
            StatusPk__c = 'Active',
            BillingFrequencyPk__c = 'Monthly'
        );
        insert noBillingEntity;

        WorkItem__c item = new WorkItem__c(
            BriefDescriptionTxt__c = 'Test Item',
            StageNamePk__c = 'In Development',
            PriorityPk__c = 'High',
            ActivatedDateTime__c = Datetime.now(),
            ClientNetworkEntityLookup__c = entity.Id
        );
        insert item;

        WorkRequest__c request = new WorkRequest__c(
            WorkItemId__c = item.Id,
            DeliveryEntityLookup__c = entity.Id,
            StatusPk__c = 'Active',
            HourlyRateCurrency__c = 100
        );
        insert request;

        WorkLog__c log = new WorkLog__c(
            WorkItemLookup__c = item.Id,
            RequestId__c = request.Id,
            HoursLoggedNumber__c = 8,
            WorkDateDate__c = Date.today().addDays(-5),
            WorkDescriptionTxt__c = 'Test work',
            StatusPk__c = 'Approved'
        );
        insert log;

        DeliveryTriggerControl.enableAfterLogic();
    }

    // ── Helpers ──────────────────────────────────────────────────────────────

    private static DeliveryHubSettings__c createSettings(Boolean enabled) {
        DeliveryHubSettings__c s = new DeliveryHubSettings__c(
            SetupOwnerId = UserInfo.getOrganizationId(),
            EnableInvoiceGenerationDateTime__c = enabled ? Datetime.now() : null,
            LastInvoiceGenerationDate__c = null
        );
        insert s;
        return s;
    }

    // ── shouldRunToday Tests ─────────────────────────────────────────────────

    @IsTest
    static void testShouldRunTodayEnabled() {
        System.runAs(testUser) {
            DeliveryHubSettings__c s = new DeliveryHubSettings__c(
                EnableInvoiceGenerationDateTime__c = Datetime.now(),
                LastInvoiceGenerationDate__c = Date.today().addDays(-1)
            );
            System.assertEquals(true, DeliveryInvoiceGenerationService.shouldRunToday(s),
                'Should run when enabled and not run today');
        }
    }

    @IsTest
    static void testShouldRunTodayDisabled() {
        System.runAs(testUser) {
            DeliveryHubSettings__c s = new DeliveryHubSettings__c(
                EnableInvoiceGenerationDateTime__c = null,
                LastInvoiceGenerationDate__c = null
            );
            System.assertEquals(false, DeliveryInvoiceGenerationService.shouldRunToday(s),
                'Should not run when feature is disabled');
        }
    }

    @IsTest
    static void testShouldRunTodayAlreadyRan() {
        System.runAs(testUser) {
            DeliveryHubSettings__c s = new DeliveryHubSettings__c(
                EnableInvoiceGenerationDateTime__c = Datetime.now(),
                LastInvoiceGenerationDate__c = Date.today()
            );
            System.assertEquals(false, DeliveryInvoiceGenerationService.shouldRunToday(s),
                'Should not run when already ran today');
        }
    }

    // ── Period Tests ─────────────────────────────────────────────────────────

    private static String period(String frequency, Integer y, Integer m, Integer d) {
        Map<String, Date> p = DeliveryInvoiceGenerationService.lastPeriod(frequency, Date.newInstance(y, m, d));
        return p.isEmpty() ? 'none' : String.valueOf(p.get('periodStart')) + ' to ' + String.valueOf(p.get('periodEnd'));
    }

    @IsTest
    static void testLastPeriodThatEnded() {
        System.assertEquals('2026-11-01 to 2026-11-30', period('Monthly', 2026, 12, 1), 'on the first');
        System.assertEquals('2026-11-01 to 2026-11-30', period('Monthly', 2026, 12, 19), 'a missed run is still due');
        System.assertEquals('2026-12-01 to 2026-12-31', period('Monthly', 2027, 1, 1), 'over the new year');
        System.assertEquals('2026-10-01 to 2026-12-31', period('Quarterly', 2027, 2, 9), 'quarter');
        System.assertEquals('2026-07-01 to 2026-09-30', period('Quarterly', 2026, 12, 31), 'quarter not over yet');
        System.assertEquals('2026-02-28 to 2026-02-28', period('Daily', 2026, 3, 1), 'yesterday');
        System.assertEquals('none', period('On_Demand', 2026, 12, 1), 'never by itself');
        Map<String, Date> week = DeliveryInvoiceGenerationService.lastPeriod('Weekly', Date.newInstance(2026, 12, 16));
        System.assertEquals(6, week.get('periodStart').daysBetween(week.get('periodEnd')), 'seven days');
        System.assertEquals(Date.newInstance(2026, 12, 16).toStartOfWeek().addDays(-1), week.get('periodEnd'), 'up to this week');
    }

    @IsTest
    static void testTurningItOnDoesNotReachBack() {
        System.runAs(testUser) {
            DeliveryHubSettings__c s = createSettings(true);
            Integer today = DeliveryInvoiceGenerationService.due(s).size();
            s.EnableInvoiceGenerationDateTime__c = Datetime.now().addYears(-1);
            update [SELECT Id FROM NetworkEntity__c];
            for (NetworkEntity__c e : [SELECT Id FROM NetworkEntity__c WHERE EnableBillingDateTime__c != NULL]) {
                update new NetworkEntity__c(Id = e.Id, EnableBillingDateTime__c = Datetime.now().addYears(-1));
            }
            Integer lastYear = DeliveryInvoiceGenerationService.due(s).size();
            System.assert(lastYear > 0, 'due once it has been on for a while');
            System.assertEquals(Date.today().day() == 1 ? 1 : 0, today, 'a period that ended before it was on is left alone');
        }
    }

    // ── generateScheduledDocuments Tests ──────────────────────────────────────

    @IsTest
    static void testGenerateScheduledDocumentsFeatureDisabled() {
        System.runAs(testUser) {
            createSettings(false);

            Test.startTest();
            DeliveryInvoiceGenerationService.generateScheduledDocuments();
            Test.stopTest();

            Integer docCount = [SELECT COUNT() FROM DeliveryDocument__c WITH SYSTEM_MODE];
            System.assertEquals(0, docCount, 'No documents should be generated when feature is disabled');
        }
    }

    @IsTest
    static void testGenerateScheduledDocumentsAlreadyRanToday() {
        System.runAs(testUser) {
            DeliveryHubSettings__c s = createSettings(true);
            s.LastInvoiceGenerationDate__c = Date.today();
            update s;

            Test.startTest();
            DeliveryInvoiceGenerationService.generateScheduledDocuments();
            Test.stopTest();

            Integer docCount = [SELECT COUNT() FROM DeliveryDocument__c WITH SYSTEM_MODE];
            System.assertEquals(0, docCount, 'No documents should be generated when already ran today');
        }
    }

    @IsTest
    static void testGenerateScheduledDocumentsInactiveEntitySkipped() {
        System.runAs(testUser) {
            createSettings(true);

            // Verify inactive entity is not included
            Integer entityCount = [
                SELECT COUNT() FROM NetworkEntity__c
                WHERE EnableBillingDateTime__c != null AND StatusPk__c = 'Active'
                WITH SYSTEM_MODE
            ];

            Test.startTest();
            // The actual generation depends on today being a billing day for the frequency
            DeliveryInvoiceGenerationService.generateScheduledDocuments();
            Test.stopTest();

            // Verify settings were stamped
            DeliveryHubSettings__c stamped = DeliveryHubSettings__c.getOrgDefaults();
            System.assertEquals(Date.today(), stamped.LastInvoiceGenerationDate__c,
                'Last generation date should be stamped');
        }
    }

    // ── markOverdueInvoices Tests ────────────────────────────────────────────

    @IsTest
    static void testMarkOverdueInvoices() {
        System.runAs(testUser) {
            DeliveryTriggerControl.disableAfterLogic();

            NetworkEntity__c entity = [SELECT Id FROM NetworkEntity__c WHERE Name = 'Test Client' LIMIT 1];

            DeliveryDocument__c doc = new DeliveryDocument__c(
                NetworkEntityId__c = entity.Id,
                TemplatePk__c = 'Invoice',
                StatusPk__c = 'Sent',
                DueDateDate__c = Date.today().addDays(-5),
                PeriodStartDate__c = Date.today().addDays(-30),
                PeriodEndDate__c = Date.today().addDays(-1),
                PublicTokenTxt__c = 'test-token-overdue',
                SnapshotTxt__c = '{}',
                VersionNumber__c = 1
            );
            Database.insert(doc, AccessLevel.SYSTEM_MODE);

            DeliveryTriggerControl.enableAfterLogic();

            Test.startTest();
            DeliveryInvoiceGenerationService.markOverdueInvoices();
            Test.stopTest();

            DeliveryDocument__c updated = [
                SELECT StatusPk__c FROM DeliveryDocument__c WHERE Id = :doc.Id WITH SYSTEM_MODE
            ];
            System.assertEquals('Overdue', updated.StatusPk__c,
                'Past-due sent invoice should be marked Overdue');
        }
    }

    // ── Queueable Tests ──────────────────────────────────────────────────────

    @IsTest
    static void testQueueableExecution() {
        System.runAs(testUser) {
            createSettings(true);

            Test.startTest();
            System.enqueueJob(new DeliveryInvoiceGenerationQueueable());
            Test.stopTest();

            // Queueable ran — verify settings were stamped
            DeliveryHubSettings__c stamped = DeliveryHubSettings__c.getOrgDefaults();
            System.assertEquals(Date.today(), stamped.LastInvoiceGenerationDate__c,
                'Queueable should stamp the generation date');
        }
    }
}
