/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Records a payment a person types, for deliveryRecordPayment.
 *               Refuses what is more likely a mistake than money: nothing,
 *               more than this invoice still owes, a day that has not come, or
 *               an invoice that never went out. One form records one payment.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity, PMD.NcssMethodCount')
public with sharing class DeliveryPaymentController {

    private static final Set<String> CAN_BE_PAID = new Set<String>{ 'Sent', 'Viewed', 'Overdue', 'Approved', 'Disputed' };

    /** The last refusal. A packaged AuraHandledException hides its text from tests. */
    @TestVisible
    private static String lastRefusal;

    /** @description Where an invoice stands. */
    public class Standing {
        @AuraEnabled public Decimal total;
        @AuraEnabled public Decimal paid;
        @AuraEnabled public Decimal owed;
        @AuraEnabled public String status;
    }

    /**
     * @description Records one payment.
     * @param documentId The invoice.
     * @param amount What arrived.
     * @param paymentDate The day it arrived.
     * @param note Check number or other note.
     * @param requestKey One-time key made when the form opened.
     * @return Where the invoice stands now.
     */
    @SuppressWarnings('PMD.ExcessiveParameterList')
    @AuraEnabled
    public static Standing recordPayment(Id documentId, Decimal amount, Date paymentDate, String note, String requestKey) {
        if (!DeliveryAccessService.isAdmin()) {
            throw refusal('Only a Delivery Hub admin can record payments.');
        }
        if (String.isBlank(requestKey)) {
            throw refusal('Close this form and open it again.');
        }
        if (amount == null || amount <= 0) {
            throw refusal('Enter an amount above zero.');
        }
        if (amount.setScale(2) != amount) {
            throw refusal('Enter the amount in dollars and cents.');
        }
        if (paymentDate == null || paymentDate > Date.today()) {
            throw refusal('Enter the day the money arrived. It can\'t be a day that has not come yet.');
        }
        List<DeliveryDocument__c> docs = [
            SELECT Id, Name, TemplatePk__c, StatusPk__c, TotalCurrency__c FROM DeliveryDocument__c
            WHERE Id = :documentId WITH SYSTEM_MODE FOR UPDATE
        ];
        if (docs.isEmpty() || docs[0].TemplatePk__c != 'Invoice') {
            throw refusal('This is not an invoice.');
        }
        // The same form again: the money is in, so say where it stands instead of adding it twice.
        if ([SELECT COUNT() FROM DeliveryTransaction__c WHERE RequestKeyTxt__c = :requestKey WITH SYSTEM_MODE] > 0) {
            return standing(documentId);
        }
        if (docs[0].StatusPk__c == 'Paid') {
            throw refusal(docs[0].Name + ' is already paid. Nothing was recorded.');
        }
        if (!CAN_BE_PAID.contains(docs[0].StatusPk__c)) {
            throw refusal('Mark ' + docs[0].Name + ' as sent before you record a payment on it.');
        }
        Decimal owed = standing(documentId).owed;
        if (amount > owed) {
            throw refusal(docs[0].Name + ' still owes ' + DeliveryBillableHoursService.dollars(owed)
                + '. Record that much here, and the rest on the invoice it was meant for. Nothing was recorded.');
        }
        DeliveryDocPaymentService.recordPayment(documentId, amount, paymentDate, note == null ? null : note.trim().left(255), requestKey);
        return standing(documentId);
    }

    private static Standing standing(Id documentId) {
        DeliveryDocument__c doc = [
            SELECT TotalCurrency__c, StatusPk__c FROM DeliveryDocument__c WHERE Id = :documentId WITH SYSTEM_MODE
        ];
        Standing s = new Standing();
        s.total = doc.TotalCurrency__c == null ? 0 : doc.TotalCurrency__c;
        s.paid = DeliveryDocQueryService.getTotalPaid(documentId);
        s.owed = Math.max(0, s.total - s.paid);
        s.status = doc.StatusPk__c;
        return s;
    }

    private static AuraHandledException refusal(String message) {
        lastRefusal = message;
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
