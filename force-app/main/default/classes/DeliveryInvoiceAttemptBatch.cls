/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tries every open automatic invoice, one per transaction. When
 *               some are still open at the end, the person whose schedule this
 *               is gets one notification naming how many.
 * @author       Cloud Nimbus LLC
 */
public without sharing class DeliveryInvoiceAttemptBatch implements Database.Batchable<SObject> {

    /**
     * @description The open attempts.
     * @param ctx Batch context.
     * @return Query for attempts not solved yet.
     */
    public Database.QueryLocator start(Database.BatchableContext ctx) {
        return Database.getQueryLocator([
            SELECT Id FROM InvoiceAttempt__c WHERE SolvedDateTime__c = NULL WITH SYSTEM_MODE ORDER BY CreatedDate
        ]);
    }

    /**
     * @description Tries the invoices of one chunk; run it with a size of 1.
     * @param ctx Batch context.
     * @param attempts The attempts.
     */
    public void execute(Database.BatchableContext ctx, List<InvoiceAttempt__c> attempts) {
        for (InvoiceAttempt__c a : attempts) {
            DeliveryInvoiceAttemptService.tryOne(a.Id);
        }
    }

    /**
     * @description Says so when something still needs a look.
     * @param ctx Batch context.
     */
    public void finish(Database.BatchableContext ctx) {
        List<InvoiceAttempt__c> open = [
            SELECT ClientLookup__c, ClientLookup__r.Name FROM InvoiceAttempt__c
            WHERE SolvedDateTime__c = NULL WITH SYSTEM_MODE ORDER BY CreatedDate LIMIT 200
        ];
        if (open.isEmpty()) {
            return;
        }
        System.enqueueJob(new DeliveryNotificationQueueable(
            new Set<Id>{ UserInfo.getUserId() },
            open.size() == 1 ? 'An automatic invoice was not made' : open.size() + ' automatic invoices were not made',
            open[0].ClientLookup__r.Name + (open.size() == 1 ? '' : ' and others') + '. The Documents tab says why.',
            open[0].ClientLookup__c));
    }
}
