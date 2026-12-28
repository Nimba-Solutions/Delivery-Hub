/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryPaymentController and the balance on open
 *               invoices: every way a balance can change corrects the drafts,
 *               sent invoices never change, and mistakes are refused.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryPaymentControllerTest {

    private static final Date THIS_MONTH = Date.today().toStartOfMonth();

    private static Id invoice(Integer monthsBack, Decimal hours, String status) {
        NetworkEntity__c c = TestDataFactory.defaultClient();
        update new NetworkEntity__c(Id = c.Id, DefaultHourlyRateCurrency__c = 100);
        Date first = THIS_MONTH.addMonths(-monthsBack);
        WorkItem__c wi = TestDataFactory.createWorkItem(new Map<String, Object>{ 'ClientNetworkEntityLookup__c' => c.Id });
        TestDataFactory.createWorkLog(wi.Id, hours, first, new Map<String, Object>{ 'StatusPk__c' => 'Approved' });
        Id docId = DeliveryDocumentController.generateDocument(c.Id, 'Invoice', first, first.addMonths(1).addDays(-1), null);
        if (status != 'Draft') {
            DeliveryDocumentController.updateDocumentStatus(docId, status);
        }
        return docId;
    }

    private static Decimal meta(Id docId, String key) {
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(
            [SELECT MetadataTxt__c FROM DeliveryDocument__c WHERE Id = :docId].MetadataTxt__c);
        return (Decimal) m.get(key);
    }

    private static String refusalFrom(Id docId, Decimal amount, Date day, String key) {
        try {
            DeliveryPaymentController.recordPayment(docId, amount, day, null, key);
        } catch (AuraHandledException e) {
            return DeliveryPaymentController.lastRefusal;
        }
        return null;
    }

    /** @description A part payment shows what is owed and corrects the open draft; the rest marks it paid. */
    @IsTest
    static void testPaymentCorrectsTheOpenDraft() {
        Id november = invoice(1, 10, 'Sent');
        Id december = invoice(0, 5, 'Draft');
        System.assertEquals(1000, meta(december, 'priorBalance'), 'all of it owed before');

        Test.startTest();
        DeliveryPaymentController.Standing s =
            DeliveryPaymentController.recordPayment(november, 400, Date.today(), 'Check 12', 'k1');
        System.assertEquals(600, s.owed, 'still owed');
        System.assertEquals('Sent', s.status, 'not paid yet');
        System.assertEquals(600, meta(december, 'priorBalance'), 'the draft follows');
        System.assertEquals(1100, meta(december, 'amountDue'), 'and its total due');
        s = DeliveryPaymentController.recordPayment(november, 600, Date.today(), null, 'k2');
        Test.stopTest();
        System.assertEquals('Paid', s.status, 'paid');
        System.assertEquals(0, meta(december, 'priorBalance'), 'nothing from before');
        System.assertEquals(500, meta(december, 'amountDue'), 'only its own');
        System.assertEquals(true, frozenCopyHolds(december), 'the frozen copy is untouched');
    }

    private static Boolean frozenCopyHolds(Id docId) {
        DeliveryDocument__c d = [SELECT SnapshotTxt__c, DocumentHashTxt__c FROM DeliveryDocument__c WHERE Id = :docId];
        return DeliveryCryptoService.computeSHA256(d.SnapshotTxt__c) == d.DocumentHashTxt__c;
    }

    /** @description The same form twice records one payment. */
    @IsTest
    static void testDoubleClickRecordsOne() {
        Id docId = invoice(1, 10, 'Sent');
        Test.startTest();
        DeliveryPaymentController.recordPayment(docId, 400, Date.today(), null, 'same');
        DeliveryPaymentController.Standing s = DeliveryPaymentController.recordPayment(docId, 400, Date.today(), null, 'same');
        Test.stopTest();
        System.assertEquals(600, s.owed, 'counted once');
        System.assertEquals(1, [SELECT COUNT() FROM DeliveryTransaction__c WHERE DocumentId__c = :docId], 'one payment');
    }

    /** @description Someone who isn't an admin can send a draft, but can't undo, set aside or replace what is owed. */
    @IsTest
    static void testOnlyAnAdminChangesWhatIsOwed() {
        Id sent = invoice(1, 10, 'Sent');
        DeliveryDocument__c doc = [SELECT NetworkEntityId__c, PeriodStartDate__c, PeriodEndDate__c FROM DeliveryDocument__c WHERE Id = :sent];
        DeliveryAccessService.adminOverride = false;
        Integer refused = 0;
        Test.startTest();
        for (String status : new List<String>{ 'Superseded', 'Superseded ', 'Paid ', 'Draft', 'Ready' }) {
            try {
                DeliveryDocumentController.updateDocumentStatus(sent, status);
            } catch (AuraHandledException e) {
                refused++;
            }
        }
        try {
            DeliveryDocumentController.generateDocument(doc.NetworkEntityId__c, 'Invoice', doc.PeriodStartDate__c, doc.PeriodEndDate__c, null);
        } catch (AuraHandledException e) {
            refused++;
        }
        DeliveryDocumentController.updateDocumentStatus(sent, 'Viewed');
        Test.stopTest();
        System.assertEquals(6, refused, 'all refused');
        System.assertEquals('Viewed', [SELECT StatusPk__c FROM DeliveryDocument__c WHERE Id = :sent].StatusPk__c, 'opening it is fine');
    }

    /** @description Mistakes are refused in words and record nothing. */
    @IsTest
    static void testRefusals() {
        Id sent = invoice(1, 10, 'Sent');
        Id draft = invoice(0, 5, 'Draft');
        Test.startTest();
        System.assert(refusalFrom(sent, 0, Date.today(), 'a').contains('above zero'), 'zero');
        System.assert(refusalFrom(sent, -5, Date.today(), 'b').contains('above zero'), 'negative');
        System.assert(refusalFrom(sent, null, Date.today(), 'c').contains('above zero'), 'blank');
        System.assert(refusalFrom(sent, 1000.01, Date.today(), 'd').contains('$1,000.00'), 'more than owed names the amount');
        System.assert(refusalFrom(sent, 1.001, Date.today(), 'e').contains('cents'), 'part of a cent');
        System.assert(refusalFrom(sent, 5, Date.today().addDays(1), 'f').contains('has not come'), 'tomorrow');
        System.assert(refusalFrom(sent, 5, null, 'g').contains('day'), 'no day');
        System.assertNotEquals(null, refusalFrom(sent, 5, Date.today(), null), 'no key');
        System.assert(refusalFrom(draft, 5, Date.today(), 'h').contains('as sent'), 'draft');
        System.assertNotEquals(null, refusalFrom(null, 5, Date.today(), 'i'), 'no invoice');
        DeliveryPaymentController.recordPayment(sent, 1000, Date.today(), null, 'j');
        System.assert(refusalFrom(sent, 1, Date.today(), 'k').contains('already paid'), 'paid');
        DeliveryAccessService.adminOverride = false;
        System.assert(refusalFrom(sent, 5, Date.today(), 'l').contains('admin'), 'client');
        Integer refused = 0;
        try {
            DeliveryDocumentController.recordPayment(sent, 5, Date.today(), null);
        } catch (AuraHandledException e) {
            refused++;
        }
        try {
            DeliveryDocumentController.updateDocumentStatus(draft, 'Paid');
        } catch (AuraHandledException e) {
            refused++;
        }
        Test.stopTest();
        System.assertEquals(2, refused, 'the older routes too');
        System.assertEquals(1, [SELECT COUNT() FROM DeliveryTransaction__c], 'only the real one');
    }

    /** @description Every other way the balance changes also reaches the draft; a sent invoice never changes. */
    @IsTest
    static void testEveryRouteCorrectsTheDraft() {
        Id november = invoice(1, 10, 'Sent');
        Id ready = invoice(0, 5, 'Ready');
        DeliveryPaymentController.recordPayment(november, 1000, Date.today(), null, 'k');
        System.assertEquals(0, meta(ready, 'priorBalance'), 'paid');
        Test.startTest();
        delete [SELECT Id FROM DeliveryTransaction__c WHERE DocumentId__c = :november];
        System.assertEquals('Sent', [SELECT StatusPk__c FROM DeliveryDocument__c WHERE Id = :november].StatusPk__c, 'a mistyped payment removed: owed again');
        System.assertEquals(1000, meta(ready, 'priorBalance'), 'the draft follows');
        DeliveryDocumentController.updateDocumentStatus(november, 'Paid');
        System.assertEquals(0, meta(ready, 'priorBalance'), 'marked paid by hand');
        DeliveryDocumentController.updateDocumentStatus(november, 'Sent');
        // Money by card is always recorded, even more than is owed.
        DeliveryDocPaymentService.recordPayment(november, 1200, Date.today(), 'Card');
        System.assertEquals(0, meta(ready, 'priorBalance'), 'by card');
        DeliveryDocumentController.updateDocumentStatus(ready, 'Sent');
        DeliveryDocumentController.updateDocumentStatus(november, 'Overdue');
        Test.stopTest();
        System.assertEquals(0, meta(ready, 'priorBalance'), 'it went out, so it stays as it was sent');
    }

    /** @description Making a draft again does not list its own older version as unpaid. */
    @IsTest
    static void testInvoiceNeverOwesItself() {
        invoice(1, 10, 'Sent');
        invoice(0, 5, 'Draft');
        Test.startTest();
        Id again = DeliveryDocumentController.generateDocument(
            TestDataFactory.defaultClient().Id, 'Invoice', THIS_MONTH, THIS_MONTH.addMonths(1).addDays(-1), null);
        Test.stopTest();
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(
            (String) DeliveryDocumentController.getDocumentNow(again).get('metadata'));
        System.assertEquals(1, ((List<Object>) m.get('unpaidInvoices')).size(), 'only the month before');
        System.assertEquals(1000, (Decimal) m.get('priorBalance'), 'and its amount');
    }
}
