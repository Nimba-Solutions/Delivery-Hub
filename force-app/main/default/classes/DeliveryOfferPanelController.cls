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
        /** Set when open items sit under this one: then those are offered, not this. */
        @AuraEnabled public ProjectDTO project;
        @AuraEnabled public Id approverId;
        @AuraEnabled public Boolean canSend;
        @AuraEnabled public List<ApproverDTO> approvers;
    }

    /**
     * @description Where the open steps of a project stand.
     */
    public class ProjectDTO {
        /** @description Open steps. */
        @AuraEnabled public Integer steps = 0;
        /** @description Steps that can be sent now, and their hours. */
        @AuraEnabled public Integer ready = 0;
        @AuraEnabled public Decimal readyHours = 0;
        @AuraEnabled public Integer waiting = 0;
        @AuraEnabled public Integer approved = 0;
        @AuraEnabled public Decimal approvedHours = 0;
        /** @description Declined or put off. These go out again one by one, never by accident. */
        @AuraEnabled public Integer declined = 0;
        /** @description Titles of steps nobody has put hours on. */
        @AuraEnabled public List<String> withoutHours = new List<String>();
        private Set<Id> readyIds = new Set<Id>();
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
        dto.project = loadProject(workItemId, false);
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

    /**
     * @description Offers every step of a project that has hours and no answer
     *              yet, each at its own estimate. Steps without hours, waiting,
     *              approved or declined are left alone. All or nothing.
     * @param projectId The item the steps are under.
     * @param approverId Who decides. Required.
     * @param expected How many steps the person saw on the button. If that has
     *        changed, nothing is sent.
     * @return How many steps now wait for the approver. The rest were approved
     *         by the approver's standing allowance.
     */
    @AuraEnabled
    public static Integer sendProject(Id projectId, Id approverId, Integer expected) {
        if (!maySend()) {
            throw refusal('Only the person running the work can send an offer. Nothing was sent.');
        }
        requireApprover(approverId);
        ProjectDTO project = loadProject(projectId, true);
        if (project == null || project.ready == 0) {
            throw refusal('No step is ready to send. Nothing was sent.');
        }
        if (project.ready != expected) {
            throw refusal('The steps changed while this page was open. Look again, then send. Nothing was sent.');
        }
        Savepoint sp = Database.setSavepoint();
        try {
            Integer waiting = 0;
            for (DeliveryWorkApprovalService.SubmitResultDTO sent :
                DeliveryWorkApprovalService.submitForApproval(project.readyIds, null, approverId)) {
                waiting += sent.autoApproved ? 0 : 1;
            }
            return waiting;
        } catch (Exception e) {
            Database.rollback(sp);
            throw refusal('The project could not be sent, and nothing was changed. ' + e.getMessage());
        }
    }

    // ── Internals ───────────────────────────────────────────────────────

    // Null when nothing open is under the item. Finished work is not offered, so it is not counted.
    private static ProjectDTO loadProject(Id projectId, Boolean toSend) {
        if (toSend) {
            // Two people can't both send it.
            List<WorkItem__c> locked = [
                SELECT Id FROM WorkItem__c WHERE ParentWorkItemLookup__c = :projectId WITH SYSTEM_MODE FOR UPDATE];
            if (locked.isEmpty()) {
                return null;
            }
        }
        Set<String> finished = DeliveryWorkflowConfigService.getAllEffortTerminalStageValues();
        ProjectDTO project = new ProjectDTO();
        for (WorkItem__c step : [
            SELECT Name, BriefDescriptionTxt__c, EstimatedHoursNumber__c, ClientPreApprovedHoursNumber__c,
                   (SELECT StatusPk__c FROM Requests__r ORDER BY CreatedDate DESC, Id DESC LIMIT 1)
            FROM WorkItem__c
            WHERE ParentWorkItemLookup__c = :projectId AND ArchivedDateTime__c = NULL
              AND TemplateMarkedDateTime__c = NULL AND StageNamePk__c NOT IN :finished
            WITH SYSTEM_MODE ORDER BY SortOrderNumber__c NULLS LAST, CreatedDate LIMIT 200
        ]) {
            project.steps++;
            countStep(project, step);
        }
        return project.steps == 0 ? null : project;
    }

    private static void countStep(ProjectDTO project, WorkItem__c step) {
        String last = step.Requests__r.isEmpty() ? null : step.Requests__r[0].StatusPk__c;
        if (last == DeliveryWorkApprovalService.REQUEST_OFFER_SENT) {
            project.waiting++;
        } else if (hasHours(step.ClientPreApprovedHoursNumber__c)) {
            project.approved++;
            project.approvedHours += step.ClientPreApprovedHoursNumber__c;
        } else if (last == DeliveryWorkApprovalService.REQUEST_INACTIVE) {
            project.declined++;
        } else if (hasHours(step.EstimatedHoursNumber__c)) {
            project.ready++;
            project.readyHours += step.EstimatedHoursNumber__c;
            project.readyIds.add(step.Id);
        } else {
            project.withoutHours.add(String.isBlank(step.BriefDescriptionTxt__c) ? step.Name : step.BriefDescriptionTxt__c);
        }
    }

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
