/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Trigger handler for WorkRequest__c. Delegates to the field
 *               tracking service for create, update, and delete DML events.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation')
public with sharing class DeliveryWorkRequestTriggerHandler {

    /** What an offer promises. None of it may change by hand while the offer waits for an answer. */
    private static final List<SObjectField> OFFER_TERMS = new List<SObjectField>{
        WorkRequest__c.StatusPk__c, WorkRequest__c.QuotedHoursNumber__c, WorkRequest__c.ApproverUserLookup__c,
        WorkRequest__c.RequestedBudgetIncreaseNumber__c, WorkRequest__c.PreApprovedHoursNumber__c,
        WorkRequest__c.RequestReasonTxt__c, WorkRequest__c.HourlyRateCurrency__c, WorkRequest__c.WorkItemId__c
    };

    /** A request in one of these counts as approved: hours on it are billable work. */
    private static final Set<String> APPROVED_STATUSES = new Set<String>{ 'Accepted', 'In Progress', 'Completed' };

    /**
     * @description Everyone with the app can edit work requests, clients
     *              included. So outside the approval service, only a Delivery
     *              Hub admin may send an offer, change one that is waiting, or
     *              mark a request approved, choose who approves it, or put work
     *              on Budget Hold that was never approved. And nobody sends an offer that has
     *              no one to answer it.
     * @param newRecords Trigger.new.
     * @param oldMap Trigger.oldMap; null on insert.
     */
    public static void guardOffers(List<WorkRequest__c> newRecords, Map<Id, WorkRequest__c> oldMap) {
        if (DeliveryTriggerControl.inboundSyncContext) {
            return;
        }
        for (WorkRequest__c req : newRecords) {
            WorkRequest__c old = oldMap == null ? null : oldMap.get(req.Id);
            String problem = DeliveryTriggerControl.approvalServiceContext ? null : offerProblem(req, old);
            if (problem != null && !DeliveryAccessService.isAdmin()) {
                req.addError(problem);
            } else if (losesItsApprover(req, old)) {
                req.ApproverUserLookup__c = DeliveryApproverService.resolveDefaultApproverId();
                if (req.ApproverUserLookup__c == null) {
                    req.addError(DeliveryWorkApprovalService.NO_APPROVER);
                }
            }
        }
    }

    // Being sent, or already waiting and having its approver removed. Older offers that never had one are left alone.
    private static Boolean losesItsApprover(WorkRequest__c req, WorkRequest__c old) {
        return req.StatusPk__c == DeliveryWorkApprovalService.REQUEST_OFFER_SENT
            && req.ApproverUserLookup__c == null
            && (old == null || old.StatusPk__c != req.StatusPk__c || old.ApproverUserLookup__c != null);
    }

    private static String offerProblem(WorkRequest__c req, WorkRequest__c old) {
        String was = old == null ? null : old.StatusPk__c;
        if (was == DeliveryWorkApprovalService.REQUEST_OFFER_SENT) {
            for (SObjectField term : OFFER_TERMS) {
                if (req.get(term) != old.get(term)) {
                    return 'This offer is waiting for an answer. Answer it in Pending Work Approvals, '
                        + 'or ask the person running the work to change it.';
                }
            }
            return null;
        }
        if (choosesApprover(req, old)) {
            return 'Only the person running the work can choose who approves it.';
        }
        if (hidesTheQuote(req, old)) {
            return 'Only the person running the work can clear quoted hours, or change them after they are approved.';
        }
        return req.StatusPk__c == was ? null : statusProblem(req.StatusPk__c, was);
    }

    // Clearing a quote, or changing it once approved, would get hours approved that nobody offered.
    private static Boolean hidesTheQuote(WorkRequest__c req, WorkRequest__c old) {
        if (old == null || req.QuotedHoursNumber__c == old.QuotedHoursNumber__c) {
            return false;
        }
        Boolean cleared = old.QuotedHoursNumber__c > 0
            && (req.QuotedHoursNumber__c == null || req.QuotedHoursNumber__c <= 0);
        // Work on Budget Hold was approved too, and goes back to approved.
        return cleared || APPROVED_STATUSES.contains(old.StatusPk__c)
            || old.StatusPk__c == DeliveryWorkCapEnforcementService.REQUEST_BUDGET_HOLD;
    }

    // A new request may name the default approver; anyone else is for the person running the work to pick.
    private static Boolean choosesApprover(WorkRequest__c req, WorkRequest__c old) {
        return old == null
            ? req.ApproverUserLookup__c != null
                && req.ApproverUserLookup__c != DeliveryApproverService.resolveDefaultApproverId()
            : req.ApproverUserLookup__c != old.ApproverUserLookup__c;
    }

    private static String statusProblem(String status, String was) {
        if (status == DeliveryWorkApprovalService.REQUEST_OFFER_SENT) {
            return 'Only the person running the work can send an offer.';
        }
        if (APPROVED_STATUSES.contains(was)) {
            return null;
        }
        // Budget Hold is for approved work that ran over: more hours turn it back into approved work.
        if (status == DeliveryWorkCapEnforcementService.REQUEST_BUDGET_HOLD) {
            return 'Only approved work can be put on Budget Hold.';
        }
        // Approved work may move on to In Progress or Completed; nothing else becomes approved by hand.
        return APPROVED_STATUSES.contains(status)
            ? 'Hours are approved in Pending Work Approvals, not by changing the status.' : null;
    }

    /**
     * @description Handles after-insert: tracks creation of work request records.
     * @param newRecords List of newly inserted WorkRequest__c records.
     */
    public static void onAfterInsert(List<WorkRequest__c> newRecords) {
        if (!DeliveryTriggerControl.runAfterLogic) { return; }
        DeliveryFieldTrackingService.trackCreates(newRecords);
    }

    /**
     * @description Handles after-update: tracks field changes on work request records.
     * @param newRecords List of updated WorkRequest__c records.
     * @param oldMap Map of pre-update WorkRequest__c records.
     */
    public static void onAfterUpdate(List<WorkRequest__c> newRecords, Map<Id, WorkRequest__c> oldMap) {
        if (!DeliveryTriggerControl.runAfterLogic) { return; }
        DeliveryFieldTrackingService.trackChanges(newRecords, oldMap);
    }

    /**
     * @description Handles before-delete: tracks deletion of work request records.
     * @param oldRecords List of WorkRequest__c records being deleted.
     */
    public static void onBeforeDelete(List<WorkRequest__c> oldRecords) {
        if (!DeliveryTriggerControl.runAfterLogic) { return; }
        DeliveryFieldTrackingService.trackDeletes(oldRecords);
    }
}
