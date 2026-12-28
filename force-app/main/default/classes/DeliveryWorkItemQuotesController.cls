/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Controller for the deliveryWorkItemQuotes LWC.
 *              Returns all WorkRequest__c quotes linked to a work item and supports bid acceptance.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation,PMD.AvoidGlobalModifier')
global with sharing class DeliveryWorkItemQuotesController {

    /** @description Represents a single vendor quote (WorkRequest__c) on a work item. */
    global class QuoteRow {
        @AuraEnabled public String id;
        @AuraEnabled public String vendorName;
        @AuraEnabled public String vendorId;
        @AuraEnabled public Decimal quotedHours;
        @AuraEnabled public Decimal hourlyRate;
        @AuraEnabled public Decimal projectedCost;
        @AuraEnabled public Decimal preApprovedHours;
        @AuraEnabled public String status;
        @AuraEnabled public String workProofUrl;
        @AuraEnabled public Boolean isAccepted;
        @AuraEnabled public Boolean canAccept;
    }

    /**
     * @description Returns all quotes (WorkRequest__c records) for a work item.
     * @param workItemId The parent WorkItem__c record Id.
     * @return List of QuoteRow wrappers.
     */
    @AuraEnabled(cacheable=true)
    global static List<QuoteRow> getQuotes(Id workItemId) {
        List<QuoteRow> rows = new List<QuoteRow>();
        Boolean admin = DeliveryAccessService.isAdmin();
        for (WorkRequest__c req : [
            SELECT Id, DeliveryEntityLookup__r.Name, DeliveryEntityLookup__c,
                   QuotedHoursNumber__c, HourlyRateCurrency__c,
                   ProjectedCostCurrency__c, PreApprovedHoursNumber__c,
                   StatusPk__c, WorkProofUrl__c
            FROM WorkRequest__c
            WHERE WorkItemId__c = :workItemId
            AND QuotedHoursNumber__c != null
            WITH SYSTEM_MODE
            ORDER BY CreatedDate ASC
        ]) {
            QuoteRow row       = new QuoteRow();
            row.id             = req.Id;
            row.vendorName     = req.DeliveryEntityLookup__r != null ? req.DeliveryEntityLookup__r.Name : 'Unknown Vendor';
            row.vendorId       = req.DeliveryEntityLookup__c;
            row.quotedHours    = req.QuotedHoursNumber__c;
            row.hourlyRate     = req.HourlyRateCurrency__c;
            row.projectedCost  = req.ProjectedCostCurrency__c;
            row.preApprovedHours = req.PreApprovedHoursNumber__c;
            row.status         = req.StatusPk__c;
            row.workProofUrl   = req.WorkProofUrl__c;
            row.isAccepted     = req.StatusPk__c == 'Accepted' || req.StatusPk__c == 'In Progress' || req.StatusPk__c == 'Completed';
            row.canAccept      = !row.isAccepted
                && (admin || req.StatusPk__c == DeliveryWorkApprovalService.REQUEST_OFFER_SENT);
            rows.add(row);
        }
        return rows;
    }

    /**
     * @description Accepts a vendor quote: sets the chosen Request to Accepted,
     *              sets all others on the same work item to Inactive. Only a Delivery
     *              Hub admin may pick a quote that was never sent for approval.
     * @param requestId The WorkRequest__c record to accept.
     * @param workItemId  The parent WorkItem__c for context (used to deactivate other bids).
     */
    @AuraEnabled
    global static void acceptQuote(Id requestId, Id workItemId) {
        DeliveryAccessService.requireApproverOrAdmin('accept a quote');
        List<WorkRequest__c> allRequests = [
            SELECT Id, StatusPk__c
            FROM WorkRequest__c
            WHERE WorkItemId__c = :workItemId
            WITH SYSTEM_MODE
        ];
        WorkRequest__c chosen;
        for (WorkRequest__c req : allRequests) {
            chosen = req.Id == requestId ? req : chosen;
        }
        if (chosen == null) {
            throw refusal('This quote is not on this work item. Refresh the page and try again.');
        }
        // An offer waiting for approval is answered the same way as in the approval list:
        // same checks, hours and stage. Work approved earlier is not stood down by it.
        if (chosen.StatusPk__c == DeliveryWorkApprovalService.REQUEST_OFFER_SENT) {
            DeliveryWorkApprovalService.approve(requestId, null, null);
            return;
        }
        if (new Set<String>{ 'Accepted', 'In Progress', 'Completed' }.contains(chosen.StatusPk__c)
            && !DeliveryAccessService.isAdmin()) {
            throw refusal('This quote is already accepted.');
        }
        if (!DeliveryAccessService.isAdmin()) {
            throw refusal('This quote has not been sent for approval yet, so it can\'t be accepted.');
        }
        List<WorkRequest__c> toUpdate = new List<WorkRequest__c>();
        for (WorkRequest__c req : allRequests) {
            String newStatus = req.Id == requestId ? 'Accepted' : 'Inactive';
            if (req.StatusPk__c != newStatus) {
                toUpdate.add(new WorkRequest__c(Id = req.Id, StatusPk__c = newStatus));
            }
        }
        if (!toUpdate.isEmpty()) {
            // FIX: SYSTEM_MODE to prevent packaging test failures on namespaced fields
            DeliveryTriggerControl.approvalServiceContext = true;
            try {
                Database.update(toUpdate, AccessLevel.SYSTEM_MODE);
            } finally {
                DeliveryTriggerControl.approvalServiceContext = false;
            }
        }
    }

    private static AuraHandledException refusal(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
