/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryOwedLaterController: put-off hours leave the
 *               invoice and join one total, are billed only when a person says
 *               so, never land on or off an invoice that was already sent, and
 *               written-off hours are gone from the total with a reason kept.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryOwedLaterControllerTest {

    private static final Date MONTH = Date.today().toStartOfMonth();
    private static final Date NEXT = MONTH.addMonths(1);

    private static WorkItem__c item(Decimal rate) {
        return TestDataFactory.createWorkItem(new Map<String, Object>{
            'BriefDescriptionTxt__c' => 'Order form', 'BillableRateCurrency__c' => rate,
            'ClientNetworkEntityLookup__c' => TestDataFactory.defaultClient().Id });
    }

    private static Id log(WorkItem__c wi, Decimal hours) {
        return TestDataFactory.createWorkLog(wi.Id, hours, MONTH, new Map<String, Object>{ 'StatusPk__c' => 'Approved' }).Id;
    }

    private static Decimal invoiced(Date month) {
        Decimal total = 0;
        for (DeliveryOwedLaterController.LogRow row :
            DeliveryOwedLaterController.getBillable(TestDataFactory.defaultClient().Id, month)) {
            total += row.hours;
        }
        return total;
    }

    private static void sentInvoice(Date month) {
        insert new DeliveryDocument__c(
            NetworkEntityId__c = TestDataFactory.defaultClient().Id, TemplatePk__c = 'Invoice', StatusPk__c = 'Sent',
            PeriodStartDate__c = month, PeriodEndDate__c = month.addMonths(1).addDays(-1), TotalCurrency__c = 1);
    }

    private static String refusalFrom(String action, List<Id> ids) {
        try {
            if (action == 'read') {
                DeliveryOwedLaterController.getOwedLater();
            } else if (action == 'choose') {
                DeliveryOwedLaterController.getBillable(null, null);
            } else if (action == 'put off') {
                DeliveryOwedLaterController.putOff(ids, 'after launch', null);
            } else if (action == 'put off, no reason') {
                DeliveryOwedLaterController.putOff(ids, ' ', null);
            } else if (action == 'bill') {
                DeliveryOwedLaterController.billNow(ids, MONTH);
            } else if (action == 'bill, no month') {
                DeliveryOwedLaterController.billNow(ids, null);
            } else if (action == 'write off') {
                DeliveryOwedLaterController.writeOff(ids, 'gift');
            } else {
                DeliveryOwedLaterController.writeOff(ids, null);
            }
        } catch (AuraHandledException e) {
            return 'refused';
        }
        return null;
    }

    /** @description One pile per client and trigger, with money where a rate is known. */
    @IsTest
    static void testTotalsByWhatTheyWaitFor() {
        WorkItem__c rated = item(100);
        WorkItem__c unrated = item(null);
        Id a = log(rated, 2);
        Id b = log(rated, 3);
        Id c = log(unrated, 1);
        Id d = log(rated, 4);
        System.assertEquals(10, invoiced(MONTH), 'all billable before');

        Test.startTest();
        System.assertEquals(5, DeliveryOwedLaterController.putOff(new List<Id>{ a, b }, ' After launch ', null).hours, 'hours put off');
        DeliveryOwedLaterController.putOff(new List<Id>{ c }, null, Date.today());
        DeliveryOwedLaterController.OwedLater owed = DeliveryOwedLaterController.getOwedLater();
        Test.stopTest();

        System.assertEquals(2, owed.piles.size(), 'two triggers');
        System.assertEquals(6, owed.hours, 'total hours');
        System.assertEquals(500, owed.amount, 'money where a rate is known');
        System.assertEquals(1, owed.hoursNoRate, 'and the hours without one, named');
        for (DeliveryOwedLaterController.Pile p : owed.piles) {
            System.assertEquals(p.waitsFor == null, p.isDue, 'only the dated one is due');
        }
        System.assertEquals(4, invoiced(MONTH), 'only what was not put off is billed');
        System.assertEquals(d, DeliveryOwedLaterController.getBillable(TestDataFactory.defaultClient().Id, MONTH)[0].logId, 'the other one');
    }

    /** @description Billing puts them on the chosen month and leaves the work date alone. */
    @IsTest
    static void testBillNow() {
        WorkItem__c wi = item(100);
        Id a = log(wi, 2);
        DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        Test.startTest();
        System.assertEquals(2, DeliveryOwedLaterController.billNow(new List<Id>{ a }, NEXT).hours, 'hours billed');
        Test.stopTest();
        System.assertEquals(2, invoiced(NEXT), 'on the month he chose');
        System.assertEquals(0, invoiced(MONTH), 'and only there');
        System.assertEquals(0, DeliveryOwedLaterController.getOwedLater().hours, 'not owed any more');
        System.assertEquals(MONTH, [SELECT WorkDateDate__c FROM WorkLog__c WHERE Id = :a].WorkDateDate__c, 'the work date is a fact');
        System.assertEquals('refused', refusalFrom('bill', new List<Id>{ a }), 'not twice');
        System.assertEquals('refused', refusalFrom('write off', new List<Id>{ a }), 'nor written off after');
    }

    /** @description Written-off hours leave the total for good and keep the reason. */
    @IsTest
    static void testWriteOff() {
        Id a = log(item(100), 2);
        DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        Test.startTest();
        System.assertEquals('refused', refusalFrom('write off, no reason', new List<Id>{ a }), 'needs a reason');
        System.assertEquals(2, DeliveryOwedLaterController.writeOff(new List<Id>{ a }, 'Goodwill'), 'hours');
        Test.stopTest();
        System.assertEquals(0, DeliveryOwedLaterController.getOwedLater().hours, 'gone from the total');
        System.assertEquals(0, invoiced(MONTH), 'on no invoice');
        System.assertEquals('Goodwill', [SELECT WrittenOffReasonTxt__c FROM WorkLog__c WHERE Id = :a].WrittenOffReasonTxt__c, 'why');
        System.assertEquals('refused', refusalFrom('bill', new List<Id>{ a }), 'can not be billed after');
    }

    /** @description A draft made earlier follows: without put-off hours, with billed ones, and set aside when empty. */
    @IsTest
    static void testDraftsFollow() {
        WorkItem__c wi = item(100);
        Id a = log(wi, 2);
        log(wi, 3);
        Id clientId = TestDataFactory.defaultClient().Id;
        DeliveryDocGenerationService.generateDocument(clientId, 'Invoice', MONTH, NEXT.addDays(-1), null);
        System.assertEquals(5, openHours(), 'both on the draft');

        Test.startTest();
        DeliveryOwedLaterController.Moved off = DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        System.assertEquals(1, off.invoices.size(), 'says which draft: ' + off.invoices);
        System.assertEquals(3, openHours(), 'the draft no longer bills them');
        DeliveryOwedLaterController.Moved billed = DeliveryOwedLaterController.billNow(new List<Id>{ a }, MONTH);
        System.assertEquals(1, billed.invoices.size(), 'says so again');
        System.assertEquals(5, openHours(), 'and now it does');
        Test.stopTest();
    }

    /** @description The item changed client after the draft: the old client's draft loses the hours too, and keeps what was typed on it. */
    @IsTest
    static void testOldClientsDraftFollows() {
        WorkItem__c wi = item(100);
        Id a = log(wi, 2);
        log(item(100), 3);
        Id draftId = DeliveryDocGenerationService.generateDocument(
            TestDataFactory.defaultClient().Id, 'Invoice', MONTH, NEXT.addDays(-1), null);
        update new DeliveryDocument__c(Id = draftId, StatusPk__c = 'Ready', AiNarrativeTxt__c = 'Thank you', TermsTxt__c = 'Net 15');
        NetworkEntity__c other = TestDataFactory.createNetworkEntity(new Map<String, Object>{ 'EntityTypePk__c' => 'Client' });
        update new WorkItem__c(Id = wi.Id, ClientNetworkEntityLookup__c = other.Id);

        Test.startTest();
        DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        Test.stopTest();
        DeliveryDocument__c now = [SELECT TotalHoursNumber__c, AiNarrativeTxt__c, TermsTxt__c, NetworkEntityId__c
            FROM DeliveryDocument__c WHERE StatusPk__c = 'Draft'];
        System.assertEquals(3, now.TotalHoursNumber__c, 'only what is still theirs');
        System.assertEquals('Thank you', now.AiNarrativeTxt__c, 'the summary stays');
        System.assertEquals('Net 15', now.TermsTxt__c, 'the terms stay');
    }

    /** @description Hours already sent to one client can't be billed to the item's new client. */
    @IsTest
    static void testNotBilledToTheNewClientToo() {
        WorkItem__c wi = item(100);
        Id a = log(wi, 2);
        Id docId = DeliveryDocGenerationService.generateDocument(
            TestDataFactory.defaultClient().Id, 'Invoice', MONTH, NEXT.addDays(-1), null);
        update new DeliveryDocument__c(Id = docId, StatusPk__c = 'Sent');
        NetworkEntity__c other = TestDataFactory.createNetworkEntity(new Map<String, Object>{ 'EntityTypePk__c' => 'Client' });
        update new WorkItem__c(Id = wi.Id, ClientNetworkEntityLookup__c = other.Id);
        Test.startTest();
        System.assertEquals('refused', refusalFrom('put off', new List<Id>{ a }), 'already billed');
        Test.stopTest();
    }

    /** @description A draft remade while its email was scheduled is not sent by the clock. */
    @IsTest
    static void testScheduledEmailIsCancelled() {
        WorkItem__c wi = item(100);
        Id a = log(wi, 2);
        log(wi, 3);
        Id docId = DeliveryDocGenerationService.generateDocument(
            TestDataFactory.defaultClient().Id, 'Invoice', MONTH, NEXT.addDays(-1), null);
        update new DeliveryDocument__c(Id = docId, StatusPk__c = 'Ready',
            ScheduledSendDateTime__c = Datetime.now().addDays(1), ScheduledRecipientEmailTxt__c = 'orders@example.com');
        Test.startTest();
        DeliveryOwedLaterController.Moved off = DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        Test.stopTest();
        System.assert(off.invoices[0].contains('scheduled email was cancelled'), off.invoices[0]);
        System.assertEquals(0, [SELECT COUNT() FROM DeliveryDocument__c WHERE ScheduledSendDateTime__c != NULL], 'nothing left to send');
    }

    /** @description A draft left with nothing is set aside, not kept at zero. */
    @IsTest
    static void testEmptyDraftIsSetAside() {
        Id a = log(item(100), 2);
        DeliveryDocGenerationService.generateDocument(TestDataFactory.defaultClient().Id, 'Invoice', MONTH, NEXT.addDays(-1), null);
        Test.startTest();
        DeliveryOwedLaterController.Moved off = DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        Test.stopTest();
        System.assert(off.invoices[0].contains('set aside'), off.invoices[0]);
        System.assertEquals(null, openHours(), 'no open invoice');
    }

    // Hours on the one unsent invoice; null when there is none.
    private static Decimal openHours() {
        List<DeliveryDocument__c> open = [SELECT TotalHoursNumber__c FROM DeliveryDocument__c WHERE StatusPk__c = 'Draft'];
        System.assert(open.size() < 2, 'never two at once');
        return open.isEmpty() ? null : open[0].TotalHoursNumber__c;
    }

    /** @description Hours can't be moved off or onto the period of an invoice that already went out. */
    @IsTest
    static void testSentInvoicesAreClosed() {
        WorkItem__c wi = item(100);
        Id a = log(wi, 2);
        DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        Id onInvoice = log(wi, 3);
        sentInvoice(MONTH);
        Test.startTest();
        System.assertEquals('refused', refusalFrom('put off', new List<Id>{ onInvoice }), 'already on a sent invoice');
        System.assertEquals('refused', refusalFrom('bill', new List<Id>{ a }), 'that invoice would miss them');
        Test.stopTest();
        System.assertEquals(2, DeliveryOwedLaterController.getOwedLater().hours, 'nothing moved');
    }

    /** @description No client means no invoice, so billing is refused and says so. */
    @IsTest
    static void testNoClientCannotBeBilled() {
        WorkItem__c wi = item(100);
        Id a = log(wi, 2);
        DeliveryOwedLaterController.putOff(new List<Id>{ a }, 'After launch', null);
        update new WorkItem__c(Id = wi.Id, ClientNetworkEntityLookup__c = null);
        Test.startTest();
        System.assertEquals(null, DeliveryOwedLaterController.getOwedLater().piles[0].clientName, 'still in the total');
        System.assertEquals('refused', refusalFrom('bill', new List<Id>{ a }), 'needs a client first');
        Test.stopTest();
    }

    /** @description All or nothing, only real choices, admins only. */
    @IsTest
    static void testRefusals() {
        WorkItem__c wi = item(100);
        Id good = log(wi, 2);
        Id rejected = TestDataFactory.createWorkLog(wi.Id, 1, MONTH, new Map<String, Object>{ 'StatusPk__c' => 'Rejected' }).Id;
        System.assertEquals('refused', refusalFrom('put off', new List<Id>{ good, rejected }), 'one is not billable');
        System.assertEquals('refused', refusalFrom('put off', new List<Id>()), 'nothing chosen');
        System.assertEquals('refused', refusalFrom('put off, no reason', new List<Id>{ good }), 'needs a trigger');
        System.assertEquals('refused', refusalFrom('bill', new List<Id>{ good }), 'was never put off');
        System.assertEquals('refused', refusalFrom('bill, no month', new List<Id>{ good }), 'needs a month');
        System.assertEquals(2, invoiced(MONTH), 'still billable');
        DeliveryAccessService.adminOverride = false;
        for (String action : new List<String>{ 'read', 'choose', 'put off', 'bill', 'write off' }) {
            System.assertEquals('refused', refusalFrom(action, new List<Id>{ good }), action);
        }
    }
}
