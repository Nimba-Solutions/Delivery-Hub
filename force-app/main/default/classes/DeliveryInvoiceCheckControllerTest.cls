/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryInvoiceCheckController: an invoice names every
 *               hour it left off and why, the client's copy never carries that
 *               list, and the month-end answer compares log by log.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryInvoiceCheckControllerTest {

    private static final Date FIRST = Date.today().toStartOfMonth();
    private static final Date LAST = FIRST.addMonths(1).addDays(-1);

    private static WorkItem__c item(String title, Id clientId, Decimal rate) {
        return TestDataFactory.createWorkItem(new Map<String, Object>{
            'BriefDescriptionTxt__c' => title, 'ClientNetworkEntityLookup__c' => clientId, 'BillableRateCurrency__c' => rate });
    }

    private static WorkLog__c log(WorkItem__c wi, Decimal hours, String status) {
        return TestDataFactory.createWorkLog(wi.Id, hours, FIRST, new Map<String, Object>{ 'StatusPk__c' => status });
    }

    private static Id invoice() {
        return DeliveryDocumentController.generateDocument(TestDataFactory.defaultClient().Id, 'Invoice', FIRST, LAST, null);
    }

    private static Map<String, Decimal> byReason(List<DeliveryInvoiceCheckService.Row> rows) {
        Map<String, Decimal> out = new Map<String, Decimal>();
        for (DeliveryInvoiceCheckService.Row r : rows) {
            out.put(r.itemLabel + ' > ' + r.reason, r.hours.stripTrailingZeros());
        }
        return out;
    }

    private static DeliveryInvoiceCheckController.ClientMonth onlyClient() {
        DeliveryInvoiceCheckController.MonthCheck m = DeliveryInvoiceCheckController.getMonth(FIRST);
        System.assertEquals(1, m.clients.size(), 'one client');
        return m.clients[0];
    }

    /** @description Each reason is named with its hours; another client's hours are not mentioned. */
    @IsTest
    static void testInvoiceNamesWhatItLeftOff() {
        Id clientId = TestDataFactory.defaultClient().Id;
        WorkItem__c good = item('Order form', clientId, 100);
        log(good, 5, 'Approved');
        log(good, 2, 'Draft');
        log(good, 1, 'Rejected');
        WorkLog__c later = log(good, 3, 'Approved');
        DeliveryOwedLaterController.putOff(new List<Id>{ later.Id }, 'After launch', null);
        log(item('Gift cards', null, 100), 4, 'Approved');
        log(item('Logo fix', clientId, null), 1.5, 'Approved');
        NetworkEntity__c other = TestDataFactory.createNetworkEntity(new Map<String, Object>{ 'EntityTypePk__c' => 'Client' });
        log(item('Secret of another client', other.Id, 100), 9, 'Draft');

        Test.startTest();
        Id docId = invoice();
        DeliveryInvoiceCheckController.LeftOff off = DeliveryInvoiceCheckController.getLeftOff(docId);
        Test.stopTest();

        System.assertEquals(new Map<String, Decimal>{
            'Order form > Not approved yet' => 2, 'Order form > Rejected' => 1,
            'Order form > Billed later: After launch' => 3, 'Gift cards > The item has no client' => 4
        }, byReason(off.rows), 'every hour left off, and why');
        System.assertEquals(10, off.hours, 'total left off');
        System.assertEquals(new Map<String, Decimal>{ 'Logo fix > ' + DeliveryInvoiceCheckService.NO_RATE => 1.5 },
            byReason(off.notes), 'billed at nothing');

        DeliveryDocument__c doc = [SELECT TotalHoursNumber__c, SnapshotTxt__c, MetadataTxt__c, PublicTokenTxt__c FROM DeliveryDocument__c WHERE Id = :docId];
        System.assertEquals(6.5, doc.TotalHoursNumber__c, 'the invoice itself is right');
        String clientCopy = JSON.serialize(DeliveryDocumentController.getDocumentByToken(doc.PublicTokenTxt__c));
        for (String hidden : new List<String>{ 'Gift cards', 'After launch', 'Secret of another client' }) {
            System.assertEquals(false, clientCopy.contains(hidden), 'the client link never says: ' + hidden);
        }
    }

    /** @description A clean invoice says so; hours logged after it are named. */
    @IsTest
    static void testNothingLeftOffThenSomethingLate() {
        WorkItem__c wi = item('Order form', TestDataFactory.defaultClient().Id, 100);
        log(wi, 5, 'Approved');
        Id docId = invoice();
        DeliveryInvoiceCheckController.LeftOff clean = DeliveryInvoiceCheckController.getLeftOff(docId);
        System.assertEquals(true, clean.canCheck, 'checked');
        System.assertEquals(0, clean.rows.size() + clean.notes.size(), 'nothing');
        log(wi, 1, 'Approved');
        Test.startTest();
        System.assertEquals(new Map<String, Decimal>{ 'Order form > ' + DeliveryInvoiceCheckService.ADDED_AFTER => 1 },
            byReason(DeliveryInvoiceCheckController.getLeftOff(docId).rows), 'late hours');
        Test.stopTest();
    }

    /** @description Hours worked in the period but billed on another month are named, never "nothing left off". */
    @IsTest
    static void testNamesHoursBilledOnAnotherMonth() {
        WorkItem__c wi = item('Order form', TestDataFactory.defaultClient().Id, 100);
        log(wi, 1, 'Approved');
        WorkLog__c moved = log(wi, 6, 'Approved');
        DeliveryOwedLaterController.putOff(new List<Id>{ moved.Id }, 'After launch', null);
        DeliveryOwedLaterController.billNow(new List<Id>{ moved.Id }, FIRST.addMonths(1));
        Id docId = invoice();
        Test.startTest();
        DeliveryInvoiceCheckController.LeftOff off = DeliveryInvoiceCheckController.getLeftOff(docId);
        Test.stopTest();
        System.assertEquals(6, off.hours, 'named');
        System.assert(off.rows[0].reason.startsWith(DeliveryInvoiceCheckService.MOVED_TO), off.rows[0].reason);
    }

    /** @description An item that moved to another client is said to have moved, not to be deleted. */
    @IsTest
    static void testItemMovedToAnotherClient() {
        WorkItem__c wi = item('Order form', TestDataFactory.defaultClient().Id, 100);
        log(wi, 4, 'Approved');
        invoice();
        NetworkEntity__c other = TestDataFactory.createNetworkEntity(new Map<String, Object>{ 'EntityTypePk__c' => 'Client' });
        update new WorkItem__c(Id = wi.Id, ClientNetworkEntityLookup__c = other.Id);
        Test.startTest();
        String said = JSON.serialize(DeliveryInvoiceCheckController.getMonth(FIRST));
        Test.stopTest();
        System.assert(said.contains('another client'), said);
        System.assertEquals(false, said.contains('deleted'), said);
    }

    /** @description A correction that nets an item to zero or less stays in the total, so it is named. */
    @IsTest
    static void testItemWithoutALineIsNamed() {
        WorkItem__c wi = item('Order form', TestDataFactory.defaultClient().Id, 100);
        log(wi, 5, 'Approved');
        log(item('Credit', TestDataFactory.defaultClient().Id, 100), -2, 'Approved');
        Test.startTest();
        DeliveryInvoiceCheckController.LeftOff off = DeliveryInvoiceCheckController.getLeftOff(invoice());
        Test.stopTest();
        System.assertEquals(1, off.notes.size(), 'one hidden item');
        System.assertEquals(DeliveryInvoiceCheckService.NO_LINE, off.notes[0].reason, 'and why');
        System.assertEquals(-2, off.notes[0].hours, 'its hours');
    }

    /** @description Yes when every approved log is on the invoice with the same hours. */
    @IsTest
    static void testMonthMatches() {
        WorkItem__c wi = item('Order form', TestDataFactory.defaultClient().Id, 100);
        log(wi, 5, 'Approved');
        log(wi, 1, 'Rejected');
        Test.startTest();
        System.assertEquals(false, onlyClient().isMatch, 'no invoice yet');
        System.assertEquals(DeliveryInvoiceCheckService.NO_INVOICE, onlyClient().reasons[0].reason, 'and says so');
        invoice();
        DeliveryInvoiceCheckController.ClientMonth c = onlyClient();
        Test.stopTest();
        System.assertEquals(true, c.isMatch, 'yes: ' + c.reasons);
        System.assertEquals(5, c.approvedHours, 'approved');
        System.assertEquals(5, c.invoicedHours, 'invoiced');
        System.assertEquals('Rejected', c.notes[0].reason, 'left off on purpose is a note');
    }

    /** @description Two changes that cancel out still make it a no. */
    @IsTest
    static void testTotalsThatCancelOutAreStillANo() {
        WorkItem__c wi = item('Order form', TestDataFactory.defaultClient().Id, 100);
        WorkLog__c a = log(wi, 5, 'Approved');
        WorkLog__c b = log(wi, 3, 'Approved');
        invoice();
        update new List<WorkLog__c>{
            new WorkLog__c(Id = a.Id, HoursLoggedNumber__c = 4), new WorkLog__c(Id = b.Id, HoursLoggedNumber__c = 4) };
        Test.startTest();
        DeliveryInvoiceCheckController.ClientMonth c = onlyClient();
        Test.stopTest();
        System.assertEquals(c.approvedHours, c.invoicedHours, 'the totals agree');
        System.assertEquals(false, c.isMatch, 'but it is not the same work');
        System.assertEquals(DeliveryInvoiceCheckService.CHANGED_AFTER, c.reasons[0].reason, 'why');
    }

    /** @description Late, deleted, moved, rejected, undecided and no-client hours are each named. */
    @IsTest
    static void testMonthNamesEveryDifference() {
        Id clientId = TestDataFactory.defaultClient().Id;
        WorkItem__c wi = item('Order form', clientId, 100);
        WorkLog__c gone = log(wi, 1, 'Approved');
        WorkLog__c rejected = log(wi, 2, 'Approved');
        WorkLog__c moved = log(wi, 3, 'Approved');
        WorkItem__c lost = item('Lost its client', clientId, 100);
        log(lost, 4, 'Approved');
        invoice();
        delete gone;
        update new WorkLog__c(Id = rejected.Id, StatusPk__c = 'Rejected');
        update new WorkLog__c(Id = moved.Id, WorkDateDate__c = FIRST.addDays(-1));
        update new WorkItem__c(Id = lost.Id, ClientNetworkEntityLookup__c = null);
        log(wi, 6, 'Approved');
        log(wi, 7, 'Draft');

        Test.startTest();
        DeliveryInvoiceCheckController.MonthCheck m = DeliveryInvoiceCheckController.getMonth(FIRST);
        Test.stopTest();
        System.assertEquals(1, m.notMatching, 'a no');
        String said = JSON.serialize(byReason(m.clients[0].reasons));
        for (String words : new List<String>{ 'deleted', 'rejected', 'another period', 'another client', 'after the invoice', 'Not approved yet' }) {
            System.assert(said.contains(words), words + ' in ' + said);
        }
        System.assertEquals(4, m.noClientHours, 'hours no invoice can pick up');
    }

    /** @description Put-off hours match on the month that bills them, not the month they were worked. */
    @IsTest
    static void testBilledLaterCountsWhereItIsBilled() {
        WorkItem__c wi = item('Order form', TestDataFactory.defaultClient().Id, 100);
        WorkLog__c wl = log(wi, 5, 'Approved');
        DeliveryOwedLaterController.putOff(new List<Id>{ wl.Id }, 'After launch', null);
        Test.startTest();
        System.assertEquals(true, onlyClient().isMatch, 'waiting on purpose is not a mismatch');
        DeliveryOwedLaterController.billNow(new List<Id>{ wl.Id }, FIRST.addMonths(1));
        System.assertEquals(0, DeliveryInvoiceCheckController.getMonth(FIRST).clients.size(), 'not this month');
        System.assertEquals(DeliveryInvoiceCheckService.NO_INVOICE,
            DeliveryInvoiceCheckController.getMonth(FIRST.addMonths(1)).clients[0].reasons[0].reason, 'next month waits for its invoice');
        Test.stopTest();
    }

    /** @description Admins only; anything that is not a readable invoice can't be checked. */
    @IsTest
    static void testLimits() {
        DeliveryDocument__c old = new DeliveryDocument__c(NetworkEntityId__c = TestDataFactory.defaultClient().Id,
            TemplatePk__c = 'Invoice', StatusPk__c = 'Sent', PeriodStartDate__c = FIRST, PeriodEndDate__c = LAST);
        insert old;
        System.assertEquals(false, DeliveryInvoiceCheckController.getLeftOff(old.Id).canCheck, 'no copy of its lines');
        System.assertEquals(false, DeliveryInvoiceCheckController.getLeftOff(null).canCheck, 'no document');
        System.assertEquals(false, onlyClient().isMatch, 'never a yes that was not checked');
        DeliveryAccessService.adminOverride = false;
        Integer refused = 0;
        try {
            DeliveryInvoiceCheckController.getLeftOff(old.Id);
        } catch (AuraHandledException e) {
            refused++;
        }
        try {
            DeliveryInvoiceCheckController.getMonth(FIRST);
        } catch (AuraHandledException e) {
            refused++;
        }
        System.assertEquals(2, refused, 'both');
    }
}
