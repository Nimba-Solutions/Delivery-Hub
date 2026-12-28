/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Payment and accounts receivable logic for DeliveryDocument__c records.
 *               Extracted from DeliveryDocumentController to reduce class size.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation')
public with sharing class DeliveryDocPaymentService {

    /**
     * @description Records a payment against a document by creating a DeliveryTransaction__c
     *              record. Auto-transitions the document status to 'Paid' when total
     *              payments meet or exceed the document total. Money that arrived is
     *              always recorded, even beyond what is owed: this is the path card
     *              payments use. A person typing a payment goes through
     *              DeliveryPaymentController, which refuses mistakes first.
     * @param documentId The DeliveryDocument__c Id.
     * @param amount The payment amount received.
     * @param paymentDate The date the payment was received.
     * @param note Optional reference number, check number, or note.
     */
    public static void recordPayment(Id documentId, Decimal amount, Date paymentDate, String note) {
        recordPayment(documentId, amount, paymentDate, note, null);
    }

    /**
     * @description recordPayment with a one-time key, so the same form can't
     *              record twice.
     * @param documentId The DeliveryDocument__c Id.
     * @param amount The payment amount received.
     * @param paymentDate The date the payment was received.
     * @param note Optional reference number, check number, or note.
     * @param requestKey Unique key, or null.
     */
    @SuppressWarnings('PMD.ExcessiveParameterList')
    public static void recordPayment(Id documentId, Decimal amount, Date paymentDate, String note, String requestKey) {
        if (documentId == null || amount == null || amount <= 0) {
            throw new AuraHandledException('A valid document ID and positive payment amount are required.');
        }
        // Locked first, so two payments at once are counted one after the other.
        DeliveryDocument__c doc = [
            SELECT Id, TotalCurrency__c, StatusPk__c
            FROM DeliveryDocument__c
            WHERE Id = :documentId
            WITH SYSTEM_MODE
            LIMIT 1
            FOR UPDATE
        ];
        Database.insert(new DeliveryTransaction__c(
            DocumentId__c = documentId,
            TypePk__c = 'Payment',
            AmountCurrency__c = amount,
            TransactionDateDate__c = paymentDate,
            NoteTxt__c = String.isNotBlank(note) ? note : null,
            RequestKeyTxt__c = requestKey
        ), AccessLevel.SYSTEM_MODE);

        // Check if total payments now cover the document total -> auto-mark Paid
        Decimal docTotal = doc.TotalCurrency__c != null ? doc.TotalCurrency__c : 0;
        if (DeliveryDocQueryService.getTotalPaid(documentId) >= docTotal) {
            doc.StatusPk__c = 'Paid';
            Database.update(doc, AccessLevel.SYSTEM_MODE);
        }
    }

    /**
     * @description Calculates the outstanding balance from all prior unpaid invoices
     *              for the given entity. Queries unpaid invoices and aggregates
     *              DeliveryTransaction__c amounts per document to compute paid totals.
     * @param entityId The NetworkEntity__c Id.
     * @param currentPeriodStart Only includes invoices with periods before this date.
     * @return The total unpaid prior balance.
     */
    @TestVisible
    public static Decimal calculatePriorBalance(Id entityId, Date currentPeriodStart) {
        List<DeliveryDocument__c> unpaidDocs = [
            SELECT Id, TotalCurrency__c
            FROM DeliveryDocument__c
            WHERE NetworkEntityId__c = :entityId
            AND TemplatePk__c = 'Invoice'
            AND StatusPk__c != 'Paid'
            AND StatusPk__c != 'Superseded'
            AND PeriodStartDate__c < :currentPeriodStart
            WITH SYSTEM_MODE
        ];
        if (unpaidDocs.isEmpty()) {
            return 0;
        }

        Set<Id> docIds = new Map<Id, DeliveryDocument__c>(unpaidDocs).keySet();
        Map<Id, Decimal> paidByDoc = aggregatePaidByDocument(docIds);

        Decimal balance = 0;
        for (DeliveryDocument__c doc : unpaidDocs) {
            Decimal docTotal = doc.TotalCurrency__c != null ? doc.TotalCurrency__c : 0;
            Decimal docPaid = paidByDoc.containsKey(doc.Id) ? paidByDoc.get(doc.Id) : 0;
            balance += (docTotal - docPaid);
        }
        return balance;
    }

    /**
     * @description Builds a summary list of all unpaid invoices for the entity.
     *              Aggregates DeliveryTransaction__c amounts per document for paid totals.
     * @param entityId The NetworkEntity__c Id to query unpaid invoices for.
     * @return List of maps containing name, period, total, paid, outstanding, and status keys.
     */
    public static List<Map<String, Object>> buildUnpaidInvoicesSummary(Id entityId) {
        return buildUnpaidInvoicesSummary(entityId, null);
    }

    /**
     * @description Unpaid invoices of an entity whose period starts before a day.
     *              An invoice lists the ones before it, never itself.
     * @param entityId The NetworkEntity__c Id to query unpaid invoices for.
     * @param before Only periods that start before this day; null for all.
     * @return List of maps containing name, period, total, paid, outstanding, and status keys.
     */
    public static List<Map<String, Object>> buildUnpaidInvoicesSummary(Id entityId, Date before) {
        List<Map<String, Object>> summary = new List<Map<String, Object>>();
        List<DeliveryDocument__c> unpaidDocs = [
            SELECT Id, Name, PeriodStartDate__c, PeriodEndDate__c,
                   TotalCurrency__c, StatusPk__c, SentDateTime__c
            FROM DeliveryDocument__c
            WHERE NetworkEntityId__c = :entityId
            AND TemplatePk__c = 'Invoice'
            AND StatusPk__c != 'Paid'
            AND StatusPk__c != 'Superseded'
            WITH SYSTEM_MODE
            ORDER BY PeriodStartDate__c ASC, Name ASC
        ];
        Map<Id, Decimal> paidByDoc = aggregatePaidByDocument(new Map<Id, DeliveryDocument__c>(unpaidDocs).keySet());
        for (DeliveryDocument__c doc : unpaidDocs) {
            if (before != null && (doc.PeriodStartDate__c == null || doc.PeriodStartDate__c >= before)) {
                continue;
            }
            Decimal total = doc.TotalCurrency__c != null ? doc.TotalCurrency__c : 0;
            Decimal paid = paidByDoc.containsKey(doc.Id) ? paidByDoc.get(doc.Id) : 0;
            Decimal outstanding = total - paid;
            if (outstanding <= 0) {
                continue;
            }
            Map<String, Object> item = new Map<String, Object>();
            item.put('name', doc.Name);
            item.put('periodStart', String.valueOf(doc.PeriodStartDate__c));
            item.put('periodEnd', String.valueOf(doc.PeriodEndDate__c));
            item.put('total', total);
            item.put('paid', paid);
            item.put('outstanding', outstanding);
            item.put('status', doc.StatusPk__c);
            summary.add(item);
        }
        return summary;
    }

    /**
     * @description Works out the earlier balance again on every invoice that has
     *              not gone out yet (Draft or Ready) and saves the ones that
     *              changed. Invoices already sent never change. The balance sits
     *              in the document's metadata, not in its frozen copy, so the
     *              tamper check still holds.
     * @param entityIds Clients whose payments or invoices changed.
     */
    public static void correctOpenInvoices(Set<Id> entityIds) {
        List<DeliveryDocument__c> changed = new List<DeliveryDocument__c>();
        for (DeliveryDocument__c doc : [
            SELECT Id, NetworkEntityId__c, PeriodStartDate__c, TotalCurrency__c, MetadataTxt__c
            FROM DeliveryDocument__c
            WHERE NetworkEntityId__c IN :entityIds AND NetworkEntityId__c != NULL
            AND TemplatePk__c = 'Invoice' AND StatusPk__c IN ('Draft', 'Ready')
            AND PeriodStartDate__c != NULL
            WITH SYSTEM_MODE
            ORDER BY PeriodStartDate__c DESC
            LIMIT 20
        ]) {
            Map<String, Object> meta = String.isBlank(doc.MetadataTxt__c)
                ? new Map<String, Object>() : (Map<String, Object>) JSON.deserializeUntyped(doc.MetadataTxt__c);
            Decimal before = (Decimal) meta.get('priorBalance');
            String listBefore = JSON.serialize(meta.get('unpaidInvoices'));
            putBalance(meta, doc.NetworkEntityId__c, doc.PeriodStartDate__c, doc.TotalCurrency__c);
            // Compared as read back from text, so 100 and 100.00 count as the same.
            String listNow = JSON.serialize(((Map<String, Object>) JSON.deserializeUntyped(JSON.serialize(meta))).get('unpaidInvoices'));
            if (before != (Decimal) meta.get('priorBalance') || listBefore != listNow) {
                if (before != (Decimal) meta.get('priorBalance')) {
                    meta.put('balanceCorrectedOn', String.valueOf(Date.today()));
                }
                changed.add(new DeliveryDocument__c(Id = doc.Id, MetadataTxt__c = JSON.serialize(meta)));
            }
        }
        if (!changed.isEmpty()) {
            Database.update(changed, AccessLevel.SYSTEM_MODE);
        }
    }

    /**
     * @description Puts what is still owed from earlier invoices into an
     *              invoice's metadata: the total, the list, and the amount due.
     * @param meta The metadata to fill.
     * @param entityId The client.
     * @param periodStart First day of this invoice's period.
     * @param charges This invoice's own total.
     */
    @SuppressWarnings('PMD.OperationWithLimitsInLoop')
    public static void putBalance(Map<String, Object> meta, Id entityId, Date periodStart, Decimal charges) {
        Decimal prior = calculatePriorBalance(entityId, periodStart);
        meta.put('priorBalance', prior);
        meta.put('amountDue', (charges == null ? 0 : charges) + prior);
        meta.put('unpaidInvoices', buildUnpaidInvoicesSummary(entityId, periodStart));
    }

    /**
     * @description After payments change: corrects open invoices, and an invoice
     *              marked Paid by payments that no longer cover it is owed again.
     * @param txns The payments that were added, changed or removed.
     * @param wereRemoved true when they are gone or lower now.
     */
    public static void afterPaymentsChanged(List<DeliveryTransaction__c> txns, Boolean wereRemoved) {
        Set<Id> docIds = new Set<Id>();
        for (DeliveryTransaction__c t : txns) {
            docIds.add(t.DocumentId__c);
        }
        Set<Id> entityIds = new Set<Id>();
        List<DeliveryDocument__c> owedAgain = new List<DeliveryDocument__c>();
        Map<Id, Decimal> paidByDoc = aggregatePaidByDocument(docIds);
        for (DeliveryDocument__c doc : [
            SELECT Id, NetworkEntityId__c, StatusPk__c, TotalCurrency__c
            FROM DeliveryDocument__c WHERE Id IN :docIds WITH SYSTEM_MODE
        ]) {
            entityIds.add(doc.NetworkEntityId__c);
            Decimal paid = paidByDoc.containsKey(doc.Id) ? paidByDoc.get(doc.Id) : 0;
            if (wereRemoved && doc.StatusPk__c == 'Paid' && doc.TotalCurrency__c != null && paid < doc.TotalCurrency__c) {
                owedAgain.add(new DeliveryDocument__c(Id = doc.Id, StatusPk__c = 'Sent'));
            }
        }
        if (!owedAgain.isEmpty()) {
            Database.update(owedAgain, AccessLevel.SYSTEM_MODE);
        }
        correctOpenInvoices(entityIds);
    }

    /**
     * @description Aggregates paid amounts across multiple documents. Returns a map
     *              of document Id to total paid amount from DeliveryTransaction__c records.
     * @param docIds The set of DeliveryDocument__c Ids to aggregate.
     * @return Map of document Id to total paid Decimal.
     */
    public static Map<Id, Decimal> aggregatePaidByDocument(Set<Id> docIds) {
        Map<Id, Decimal> paidByDoc = new Map<Id, Decimal>();
        for (AggregateResult ar : [
            SELECT DocumentId__c docId, SUM(AmountCurrency__c) totalPaid
            FROM DeliveryTransaction__c
            WHERE DocumentId__c IN :docIds
            WITH SYSTEM_MODE
            GROUP BY DocumentId__c
        ]) {
            Id dId = (Id) ar.get('docId');
            Decimal paid = ar.get('totalPaid') != null ? (Decimal) ar.get('totalPaid') : 0;
            paidByDoc.put(dId, paid);
        }
        return paidByDoc;
    }
}
