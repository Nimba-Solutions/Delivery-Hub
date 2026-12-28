/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Trigger handler for DeliveryDocument__c. Delegates to the field
 *               tracking service for create, update, and delete DML events.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public with sharing class DeliveryDocumentTriggerHandler {

    /**
     * @description Handles after-insert: tracks creation of document records.
     * @param newRecords List of newly inserted DeliveryDocument__c records.
     */
    public static void onAfterInsert(List<DeliveryDocument__c> newRecords) {
        if (!DeliveryTriggerControl.runAfterLogic) { return; }
        DeliveryFieldTrackingService.trackCreates(newRecords);
        correctBalances(newRecords, null);
    }

    /**
     * @description Handles after-update: tracks field changes on document records.
     * @param newRecords List of updated DeliveryDocument__c records.
     * @param oldMap Map of pre-update DeliveryDocument__c records.
     */
    public static void onAfterUpdate(List<DeliveryDocument__c> newRecords, Map<Id, DeliveryDocument__c> oldMap) {
        if (!DeliveryTriggerControl.runAfterLogic) { return; }
        DeliveryFieldTrackingService.trackChanges(newRecords, oldMap);
        correctBalances(newRecords, oldMap);
    }

    /**
     * @description Handles before-delete: tracks deletion of document records.
     * @param oldRecords List of DeliveryDocument__c records being deleted.
     */
    public static void onBeforeDelete(List<DeliveryDocument__c> oldRecords) {
        if (!DeliveryTriggerControl.runAfterLogic) { return; }
        DeliveryFieldTrackingService.trackDeletes(oldRecords);
    }

    /**
     * @description Handles after-delete: later invoices no longer owe it.
     * @param oldRecords The deleted DeliveryDocument__c records.
     */
    public static void onAfterDelete(List<DeliveryDocument__c> oldRecords) {
        if (!DeliveryTriggerControl.runAfterLogic) { return; }
        correctBalances(oldRecords, null);
    }

    // An invoice that is made, paid, cancelled or changed changes what later open ones say is still owed.
    private static void correctBalances(List<DeliveryDocument__c> docs, Map<Id, DeliveryDocument__c> oldMap) {
        Set<Id> entityIds = new Set<Id>();
        for (DeliveryDocument__c doc : docs) {
            DeliveryDocument__c old = oldMap == null ? null : oldMap.get(doc.Id);
            if (doc.TemplatePk__c == 'Invoice' && doc.NetworkEntityId__c != null && (old == null
                || old.StatusPk__c != doc.StatusPk__c || old.TotalCurrency__c != doc.TotalCurrency__c
                || old.PeriodStartDate__c != doc.PeriodStartDate__c || old.NetworkEntityId__c != doc.NetworkEntityId__c)) {
                entityIds.add(doc.NetworkEntityId__c);
                if (old != null) {
                    entityIds.add(old.NetworkEntityId__c);
                }
            }
        }
        if (!entityIds.isEmpty()) {
            DeliveryDocPaymentService.correctOpenInvoices(entityIds);
        }
    }
}
