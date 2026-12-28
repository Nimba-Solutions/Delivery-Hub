/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Backs the Approval panel on the work item page: one place to
 *               see where an item stands with its approver, and one button that
 *               does the whole offer (hours, approver, send, stage) through
 *               DeliveryWorkApprovalService.submitForApproval.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public with sharing class DeliveryOfferPanelController {

    private static final Integer REASON_MAX = 255;

    public static final String STATE_NOT_SENT = 'not_sent';
    public static final String STATE_WAITING = 'waiting';
    public static final String STATE_APPROVED = 'approved';
    public static final String STATE_DECLINED = 'declined';

    /**
     * @description Where one item stands with its approver.
     */
    public class OfferDTO {
        @AuraEnabled public String state;
        @AuraEnabled public Decimal estimatedHours;
        @AuraEnabled public Decimal approvedHours;
        @AuraEnabled public Decimal loggedHours;
        @AuraEnabled public Decimal waitingHours;
        /** True when what waits is a request for extra hours, on top of approved ones. */
        @AuraEnabled public Boolean waitingIsExtra = false;
        /** Why the last request for extra hours was turned down; blank otherwise. */
        @AuraEnabled public String extraDeclinedReason;
        @AuraEnabled public Datetime waitingSince;
        @AuraEnabled public String waitingFor;
        @AuraEnabled public String declineReason;
        /** True when the approver said "not now" (Backlog) instead of declining. */
        @AuraEnabled public Boolean deferred = false;
        @AuraEnabled public String itemLabel;
        @AuraEnabled public Id approverId;
        @AuraEnabled public Boolean canSend;
        @AuraEnabled public List<ApproverDTO> approvers;
    }

    /**
     * @description One person an offer can go to.
     */
    public class ApproverDTO {
        @AuraEnabled public String label;
        @AuraEnabled public Id value;
    }

    /**
     * @description Loads the panel.
     * @param workItemId The work item.
     * @return The offer state, or null when the item is not visible.
     */
    @AuraEnabled(cacheable=true)
    public static OfferDTO getOffer(Id workItemId) {
        List<WorkItem__c> found = loadItem(workItemId);
        if (found.isEmpty()) {
            return null;
        }
        WorkItem__c wi = found[0];
        OfferDTO dto = new OfferDTO();
        dto.itemLabel = String.isBlank(wi.BriefDescriptionTxt__c) ? wi.Name : wi.BriefDescriptionTxt__c;
        dto.estimatedHours = wi.EstimatedHoursNumber__c;
        dto.approvedHours = wi.ClientPreApprovedHoursNumber__c;
        dto.loggedHours = wi.TotalLoggedHoursSum__c;
        dto.approverId = DeliveryApproverService.resolveDefaultApproverId();
        dto.canSend = maySend();
        dto.approvers = dto.canSend ? approverOptions() : new List<ApproverDTO>();
        dto.state = hasHours(dto.approvedHours) ? STATE_APPROVED : STATE_NOT_SENT;
        for (WorkRequest__c req : wi.Requests__r) {
            if (req.StatusPk__c == DeliveryWorkApprovalService.REQUEST_OFFER_SENT) {
                dto.state = STATE_WAITING;
                dto.waitingHours = req.QuotedHoursNumber__c;
                dto.waitingIsExtra = hasHours(req.RequestedBudgetIncreaseNumber__c);
                dto.waitingSince = req.CreatedDate;
                dto.waitingFor = req.ApproverUserLookup__r == null ? null : req.ApproverUserLookup__r.Name;
                break;
            }
        }
        if (dto.state == STATE_NOT_SENT && !wi.Requests__r.isEmpty()
            && wi.Requests__r[0].StatusPk__c == DeliveryWorkApprovalService.REQUEST_INACTIVE) {
            dto.state = STATE_DECLINED;
            dto.declineReason = wi.Requests__r[0].StandDownReasonTxt__c;
            dto.deferred = dto.declineReason != null && dto.declineReason.startsWith(DeliveryWorkApprovalService.BACKLOG_REASON);
        }
        if (dto.state == STATE_APPROVED && !wi.Requests__r.isEmpty()
            && hasHours(wi.Requests__r[0].RequestedBudgetIncreaseNumber__c)
            && wi.Requests__r[0].StatusPk__c == DeliveryWorkApprovalService.REQUEST_INACTIVE) {
            dto.extraDeclinedReason = wi.Requests__r[0].StandDownReasonTxt__c;
        }
        return dto;
    }

    /**
     * @description Asks the approver for extra hours on work that already has
     *              approved hours. Only the extra goes to them.
     * @param workItemId The work item.
     * @param extraHours Hours on top of the approved ones. Above zero.
     * @param reason Why. Required; the approver reads it.
     */
    @AuraEnabled
    public static void askForMore(Id workItemId, Decimal extraHours, String reason) {
        if (!maySend()) {
            throw refusal('Only the person running the work can ask for more hours. Nothing was sent.');
        }
        if (!hasHours(extraHours)) {
            throw refusal('Enter the extra hours first. Nothing was sent.');
        }
        if (String.isBlank(reason)) {
            throw refusal('Say why, so the approver can decide. Nothing was sent.');
        }
        if (reason.trim().length() > REASON_MAX) {
            throw refusal('The reason can hold ' + REASON_MAX + ' characters. Nothing was sent.');
        }
        // Lock the item so two people cannot both ask.
        List<WorkItem__c> locked = [
            SELECT ClientPreApprovedHoursNumber__c FROM WorkItem__c WHERE Id = :workItemId WITH SYSTEM_MODE FOR UPDATE
        ];
        if (locked.isEmpty() || !hasHours(locked[0].ClientPreApprovedHoursNumber__c)) {
            throw refusal('This has no approved hours yet. Send it for approval first. Nothing was sent.');
        }
        DeliveryWorkApprovalService.requestIncrease(workItemId, extraHours, reason);
    }

    /**
     * @description Sends the whole offer: hours, approver, request and stage.
     *              Refuses anything that would leave a half-made offer.
     * @param workItemId The work item.
     * @param hours Hours to offer. Must be above zero.
     * @param approverId Who decides. Required.
     * @return True when the item was approved automatically under the
     *         approver's standing allowance instead of waiting for them.
     */
    @AuraEnabled
    public static Boolean sendOffer(Id workItemId, Decimal hours, Id approverId) {
        if (!maySend()) {
            throw refusal('Only the person running the work can send an offer. Nothing was sent.');
        }
        if (hours == null || hours <= 0) {
            throw refusal('Enter the hours first. Nothing was sent.');
        }
        requireApprover(approverId);
        // Lock the item so two people cannot both send it.
        List<WorkItem__c> locked = [SELECT Id FROM WorkItem__c WHERE Id = :workItemId WITH SYSTEM_MODE FOR UPDATE];
        if (locked.isEmpty()) {
            throw refusal('This item no longer exists.');
        }
        OfferDTO now = getOffer(workItemId);
        if (now.state == STATE_WAITING) {
            throw refusal('This is already waiting for an answer. Nothing was sent.');
        }
        if (now.state == STATE_APPROVED) {
            throw refusal('This already has approved hours. Ask for more hours instead.');
        }
        Savepoint sp = Database.setSavepoint();
        try {
            update new WorkItem__c(Id = workItemId, EstimatedHoursNumber__c = hours);
            return DeliveryWorkApprovalService.submitForApproval(
                new Set<Id>{ workItemId }, new Map<Id, Decimal>{ workItemId => hours }, approverId
            )[0].autoApproved;
        } catch (Exception e) {
            Database.rollback(sp);
            throw refusal('The offer could not be sent, and nothing was changed. ' + e.getMessage());
        }
    }

    // ── Internals ───────────────────────────────────────────────────────

    private static List<WorkItem__c> loadItem(Id workItemId) {
        return [
            SELECT Name, BriefDescriptionTxt__c, EstimatedHoursNumber__c, ClientPreApprovedHoursNumber__c, TotalLoggedHoursSum__c,
                   (SELECT StatusPk__c, QuotedHoursNumber__c, StandDownReasonTxt__c, CreatedDate,
                           RequestedBudgetIncreaseNumber__c,
                           ApproverUserLookup__r.Name
                    FROM Requests__r
                    ORDER BY CreatedDate DESC, Id DESC)
            FROM WorkItem__c WHERE Id = :workItemId WITH SYSTEM_MODE
        ];
    }

    private static Boolean hasHours(Decimal value) {
        return value != null && value > 0;
    }

    // Clients open this page too, and some hold the same app access as the team.
    // Only a Delivery Hub admin, the person running the work, writes offers.
    private static Boolean maySend() {
        return DeliveryAccessService.isAdmin();
    }

    private static List<ApproverDTO> approverOptions() {
        List<ApproverDTO> options = new List<ApproverDTO>();
        Map<Id, String> people = DeliveryAccessService.possibleApprovers();
        for (Id userId : people.keySet()) {
            ApproverDTO option = new ApproverDTO();
            option.label = people.get(userId);
            option.value = userId;
            options.add(option);
        }
        return options;
    }

    private static void requireApprover(Id approverId) {
        if (approverId == null) {
            throw refusal('Choose who approves this. Nothing was sent.');
        }
        if (!DeliveryAccessService.possibleApprovers().containsKey(approverId)) {
            throw refusal('That person cannot open the approval list. Choose someone else. Nothing was sent.');
        }
    }

    private static AuraHandledException refusal(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
