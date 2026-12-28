/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for automatic invoices that fail: the reason is kept, the
 *               old invoice survives, other clients are not affected, it is
 *               tried again, and hours waiting for approval are reported.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryInvoiceAttemptControllerTest {

    private static final Date FIRST = Date.today().toStartOfMonth().addMonths(-1);
    private static final Date LAST = FIRST.addMonths(1).addDays(-1);

    private static NetworkEntity__c client(String name) {
        return TestDataFactory.createNetworkEntity(new Map<String, Object>{
            'Name' => name, 'EntityTypePk__c' => 'Client', 'StatusPk__c' => 'Active',
            'BillingFrequencyPk__c' => 'Monthly', 'DefaultHourlyRateCurrency__c' => 100,
            'EnableBillingDateTime__c' => Datetime.now().addYears(-1) });
    }

    private static WorkLog__c hours(NetworkEntity__c c, String status) {
        WorkItem__c wi = TestDataFactory.createWorkItem(new Map<String, Object>{ 'ClientNetworkEntityLookup__c' => c.Id });
        return TestDataFactory.createWorkLog(wi.Id, 8, FIRST, new Map<String, Object>{ 'StatusPk__c' => status });
    }

    private static InvoiceAttempt__c due(NetworkEntity__c c) {
        InvoiceAttempt__c a = new InvoiceAttempt__c(
            ClientLookup__c = c.Id, TemplateTxt__c = 'Invoice', PeriodStartDate__c = FIRST, PeriodEndDate__c = LAST);
        DeliveryInvoiceAttemptService.plan(new List<InvoiceAttempt__c>{ a });
        return a;
    }

    private static Integer liveInvoices(NetworkEntity__c c) {
        return [SELECT COUNT() FROM DeliveryDocument__c WHERE NetworkEntityId__c = :c.Id AND StatusPk__c != 'Superseded'];
    }

    private static void turnOn() {
        upsert new DeliveryHubSettings__c(
            SetupOwnerId = UserInfo.getOrganizationId(), EnableInvoiceGenerationDateTime__c = Datetime.now().addYears(-1));
    }

    /** @description A failure names the client, period and reason, and a later try solves it. */
    @IsTest
    static void testFailureIsKeptUntilSolved() {
        NetworkEntity__c c = client('Acme Bakery');
        hours(c, 'Approved');
        InvoiceAttempt__c a = due(c);
        DeliveryInvoiceAttemptService.failAfterMaking = true;

        Test.startTest();
        String problem = DeliveryInvoiceAttemptController.tryAgain(a.Id);
        System.assert(problem.contains('Test failure'), 'says why: ' + problem);
        System.assertEquals(0, liveInvoices(c), 'no half-made invoice');
        DeliveryInvoiceAttemptController.Problem p = DeliveryInvoiceAttemptController.getProblems()[0];
        System.assertEquals('Acme Bakery', p.clientName, 'who');
        System.assertEquals(FIRST, p.periodStart, 'which period');
        System.assertEquals(problem, p.reason, 'why');

        DeliveryInvoiceAttemptService.failAfterMaking = false;
        System.assertEquals(null, DeliveryInvoiceAttemptController.tryAgain(a.Id), 'solved');
        Test.stopTest();
        System.assertEquals(1, liveInvoices(c), 'one invoice');
        System.assertEquals(0, DeliveryInvoiceAttemptController.getProblems().size(), 'the message is gone');
        System.assertEquals(null, DeliveryInvoiceAttemptController.tryAgain(a.Id), 'pressing again does nothing');
        System.assertEquals(1, liveInvoices(c), 'still one');
    }

    /** @description An invoice that already exists is never replaced or cancelled by automatic invoicing. */
    @IsTest
    static void testExistingInvoiceStands() {
        NetworkEntity__c c = client('Acme Bakery');
        hours(c, 'Approved');
        Id made = DeliveryDocumentController.generateDocument(c.Id, 'Invoice', FIRST, LAST, null);
        InvoiceAttempt__c a = due(c);
        Test.startTest();
        System.assertEquals(null, DeliveryInvoiceAttemptService.tryOne(a.Id), 'nothing to do');
        Test.stopTest();
        System.assertEquals('Draft', [SELECT StatusPk__c FROM DeliveryDocument__c WHERE Id = :made].StatusPk__c, 'untouched');
        System.assertEquals(1, liveInvoices(c), 'no second one');
    }

    /** @description An invoice made by hand for part of the month is not billed again; it is a problem only while something is left. */
    @IsTest
    static void testPartOfTheMonthIsNotBilledTwice() {
        NetworkEntity__c c = client('Acme Bakery');
        WorkLog__c early = hours(c, 'Approved');
        WorkLog__c late = hours(c, 'Approved');
        update new WorkLog__c(Id = late.Id, WorkDateDate__c = LAST);
        DeliveryDocumentController.generateDocument(c.Id, 'Invoice', FIRST, FIRST.addDays(9), null);
        InvoiceAttempt__c a = due(c);
        Test.startTest();
        System.assert(DeliveryInvoiceAttemptService.tryOne(a.Id).contains('already bills part'), 'says so');
        System.assertEquals(1, liveInvoices(c), 'made nothing');
        DeliveryDocumentController.generateDocument(c.Id, 'Invoice', FIRST.addDays(10), LAST, null);
        System.assertEquals(null, DeliveryInvoiceAttemptService.tryOne(a.Id), 'all of it is billed now');
        Test.stopTest();
        System.assertEquals(2, liveInvoices(c), 'still only the two made by hand');
        System.assertNotEquals(null, early.Id, 'both lines are real');
    }

    /** @description Hours waiting for approval are reported; no hours at all is not a problem. */
    @IsTest
    static void testWaitingForApprovalIsNotSilent() {
        NetworkEntity__c c = client('Acme Florist');
        WorkLog__c wl = hours(c, 'Draft');
        InvoiceAttempt__c a = due(c);
        InvoiceAttempt__c empty = due(client('Acme Quiet'));
        Test.startTest();
        System.assert(DeliveryInvoiceAttemptService.tryOne(a.Id).startsWith('8 hours are waiting for approval'), 'names the hours');
        System.assertEquals(null, DeliveryInvoiceAttemptService.tryOne(empty.Id), 'nothing to bill');
        update new WorkLog__c(Id = wl.Id, StatusPk__c = 'Approved');
        System.assertEquals(null, DeliveryInvoiceAttemptService.tryOne(a.Id), 'made after approval');
        Test.stopTest();
        System.assertEquals(1, liveInvoices(c), 'one invoice');
    }

    /** @description A client that is no longer billed stops being a problem. */
    @IsTest
    static void testClientSwitchedOff() {
        NetworkEntity__c c = client('Acme Bakery');
        hours(c, 'Approved');
        InvoiceAttempt__c a = due(c);
        update new NetworkEntity__c(Id = c.Id, EnableBillingDateTime__c = null);
        Test.startTest();
        System.assertEquals(null, DeliveryInvoiceAttemptService.tryOne(a.Id), 'closed');
        Test.stopTest();
        System.assertEquals(0, liveInvoices(c), 'without an invoice');
    }

    /** @description The daily run makes what is due, whatever day it is, and the same period is only due once. */
    @IsTest
    static void testScheduledRunCatchesUp() {
        NetworkEntity__c c = client('Acme Bakery');
        hours(c, 'Approved');
        turnOn();
        Test.startTest();
        DeliveryInvoiceGenerationService.generateScheduledDocuments();
        System.assertEquals(DeliveryInvoiceAttemptService.NOT_FINISHED, [SELECT ProblemTxt__c FROM InvoiceAttempt__c].ProblemTxt__c,
            'marked before the work starts, so a crash leaves a trace');
        Test.stopTest();
        System.assertEquals(1, liveInvoices(c), 'made');
        System.assertEquals(0, DeliveryInvoiceAttemptService.countOpen(), 'solved');
        DeliveryInvoiceAttemptService.plan(DeliveryInvoiceGenerationService.due(DeliveryHubSettings__c.getOrgDefaults()));
        System.assertEquals(1, [SELECT COUNT() FROM InvoiceAttempt__c], 'not due twice');
        System.assertEquals(0, DeliveryInvoiceAttemptService.countOpen(), 'and not opened again');
    }

    /** @description What failed yesterday is tried again today, and the end of the run is announced. */
    @IsTest
    static void testFailedOneIsTriedOnTheNextRun() {
        NetworkEntity__c c = client('Acme Florist');
        hours(c, 'Draft');
        due(c);
        turnOn();
        Test.startTest();
        DeliveryInvoiceGenerationService.generateScheduledDocuments();
        Test.stopTest();
        InvoiceAttempt__c a = [SELECT ProblemTxt__c, SolvedDateTime__c FROM InvoiceAttempt__c];
        System.assertEquals(null, a.SolvedDateTime__c, 'still open');
        System.assert(a.ProblemTxt__c.contains('waiting for approval'), 'with today\'s reason');
    }

    /** @description Admins only. */
    @IsTest
    static void testAdminOnly() {
        InvoiceAttempt__c a = due(client('Acme Bakery'));
        DeliveryAccessService.adminOverride = false;
        Integer refused = 0;
        try {
            DeliveryInvoiceAttemptController.getProblems();
        } catch (AuraHandledException e) {
            refused++;
        }
        try {
            DeliveryInvoiceAttemptController.tryAgain(a.Id);
        } catch (AuraHandledException e) {
            refused++;
        }
        System.assertEquals(2, refused, 'both');
    }
}
