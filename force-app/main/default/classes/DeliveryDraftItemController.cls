/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Drafts made from a note, call or message, waiting for the
 *               person who captured them. Backs the "drafts" part of the
 *               Intake card.
 *
 *               A draft is NOT a work item. WorkItem__c is visible to every
 *               app user, clients included, so a proposal must not live there
 *               before someone accepts it. DraftItem__c is private: this class
 *               runs "with sharing" and also filters on the owner, so even an
 *               administrator only sees their own drafts here.
 *
 *               The source quote, the note and the suggested next step stay
 *               on the draft. They can hold private remarks, so accept never
 *               copies them.
 *
 *               SOQL is WITH SYSTEM_MODE per CLAUDE.md (WITH USER_MODE breaks
 *               in namespaced package test context).
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.ExcessiveParameterList')
public with sharing class DeliveryDraftItemController {

    /** Stage an accepted draft starts in: the same one Intake routes into. */
    private static final String STAGE_READY_FOR_SIZING = 'Ready for Sizing';

    private static final Integer TITLE_MAX = 100;
    private static final Integer REASON_MAX = 255;
    private static final Integer MESSAGE_MAX = 200;

    /**
     * @description One open draft.
     */
    public class DraftDTO {
        @AuraEnabled public Id draftId;
        @AuraEnabled public String batchKey;
        @AuraEnabled public String sourceLabel;
        @AuraEnabled public String briefDescription;
        @AuraEnabled public String details;
        @AuraEnabled public String acceptanceCriteria;
        /** One suggestion for what to do about the message. Nothing does it by itself. */
        @AuraEnabled public String nextStep;
        @AuraEnabled public String sourceQuote;
        @AuraEnabled public Boolean hasNote;
        @AuraEnabled public Decimal estimatedHours;
        @AuraEnabled public List<String> waitsOn = new List<String>();
        /** The ones among waitsOn that are still undecided. */
        @AuraEnabled public List<String> waitsOnDrafts = new List<String>();
    }

    /**
     * @description The running user's drafts that still need a decision, newest
     *              note first, in order within a note.
     * @return Open drafts (empty when there are none).
     */
    @AuraEnabled(cacheable=true)
    public static List<DraftDTO> getOpenDrafts() {
        List<DraftItem__c> open = [
            SELECT Id, BatchKeyTxt__c, SourceLabelTxt__c, BriefDescriptionTxt__c, DetailsTxt__c,
                   AcceptanceCriteriaTxt__c, SourceQuoteTxt__c, SourceNoteTxt__c, EstimatedHoursNumber__c,
                   SortOrderNumber__c, WaitsOnTxt__c, NextStepTxt__c
            FROM DraftItem__c
            WHERE OwnerId = :UserInfo.getUserId()
              AND AcceptedDateTime__c = NULL
              AND RejectedDateTime__c = NULL
            WITH SYSTEM_MODE
            ORDER BY CreatedDate DESC, BatchKeyTxt__c, SortOrderNumber__c
            LIMIT 200
        ];
        Map<String, DraftItem__c> byPosition = loadBatches(open);
        List<DraftDTO> rows = new List<DraftDTO>();
        for (DraftItem__c d : open) {
            DraftDTO dto = new DraftDTO();
            dto.draftId = d.Id;
            dto.batchKey = d.BatchKeyTxt__c;
            dto.sourceLabel = d.SourceLabelTxt__c;
            dto.briefDescription = d.BriefDescriptionTxt__c;
            dto.details = d.DetailsTxt__c;
            dto.acceptanceCriteria = d.AcceptanceCriteriaTxt__c;
            dto.nextStep = d.NextStepTxt__c;
            dto.sourceQuote = d.SourceQuoteTxt__c;
            dto.hasNote = String.isNotBlank(d.SourceNoteTxt__c);
            dto.estimatedHours = d.EstimatedHoursNumber__c;
            for (DraftItem__c blocker : blockersOf(d, byPosition)) {
                dto.waitsOn.add(blocker.BriefDescriptionTxt__c
                    + (blocker.RejectedDateTime__c == null ? '' : ' (rejected)'));
                if (blocker.RejectedDateTime__c == null && blocker.WorkItemLookup__c == null) {
                    dto.waitsOnDrafts.add(blocker.BriefDescriptionTxt__c);
                }
            }
            rows.add(dto);
        }
        return rows;
    }

    /**
     * @description The whole note a draft came from.
     * @param draftId The draft.
     * @return Note text, or null when none was kept.
     */
    @AuraEnabled(cacheable=true)
    public static String getSourceNote(Id draftId) {
        List<DraftItem__c> found = [
            SELECT SourceNoteTxt__c FROM DraftItem__c
            WHERE Id = :draftId AND OwnerId = :UserInfo.getUserId()
            WITH SYSTEM_MODE
        ];
        return found.isEmpty() ? null : found[0].SourceNoteTxt__c;
    }

    /**
     * @description Changes a draft before it is accepted.
     * @param draftId The draft.
     * @param briefDescription New title. Required.
     * @param details New details.
     * @param acceptanceCriteria New acceptance criteria.
     * @param estimatedHours New estimate; blank or zero and above.
     */
    @AuraEnabled
    public static void saveDraft(
        Id draftId, String briefDescription, String details, String acceptanceCriteria, Decimal estimatedHours
    ) {
        if (String.isBlank(briefDescription)) {
            throw refusal('Give the draft a title.');
        }
        if (estimatedHours != null && estimatedHours < 0) {
            throw refusal('Hours cannot be below zero.');
        }
        DraftItem__c d = lockOpenDraft(draftId);
        d.BriefDescriptionTxt__c = briefDescription.trim().left(TITLE_MAX);
        d.DetailsTxt__c = details;
        d.AcceptanceCriteriaTxt__c = acceptanceCriteria;
        d.EstimatedHoursNumber__c = estimatedHours;
        try {
            update d;
        } catch (DmlException e) {
            throw refusal('The draft could not be saved: ' + e.getDmlMessage(0).left(MESSAGE_MAX));
        }
    }

    /**
     * @description Turns a draft into a work item and links it to accepted
     *              drafts from the same note that it waits on or holds up.
     *              All or nothing.
     * @param draftId The draft.
     * @return Id of the new work item.
     */
    @AuraEnabled
    public static Id acceptDraft(Id draftId) {
        DraftItem__c d = lockOpenDraft(draftId);
        refuseCircularWait(d);
        refuseTooLong('Details', d.DetailsTxt__c, WorkItem__c.DetailsTxt__c.getDescribe().getLength());
        refuseTooLong('Finished when', d.AcceptanceCriteriaTxt__c,
            WorkItem__c.AcceptanceCriteriaTxt__c.getDescribe().getLength());
        Savepoint sp = Database.setSavepoint();
        try {
            WorkItem__c wi = new WorkItem__c(
                BriefDescriptionTxt__c = d.BriefDescriptionTxt__c,
                DetailsTxt__c = toHtml(d.DetailsTxt__c),
                AcceptanceCriteriaTxt__c = toHtml(d.AcceptanceCriteriaTxt__c),
                EstimatedHoursNumber__c = d.EstimatedHoursNumber__c,
                StageNamePk__c = STAGE_READY_FOR_SIZING,
                StatusPk__c = 'New',
                PriorityPk__c = 'Medium',
                ActivatedDateTime__c = Datetime.now()
            );
            insert wi;
            d.WorkItemLookup__c = wi.Id;
            d.AcceptedDateTime__c = Datetime.now();
            update d;
            insert dependenciesFor(d);
            return wi.Id;
        } catch (DmlException e) {
            Database.rollback(sp);
            throw refusal('The work item could not be created: ' + e.getDmlMessage(0).left(MESSAGE_MAX));
        }
    }

    /**
     * @description Rejects a draft and keeps the reason. Creates nothing.
     * @param draftId The draft.
     * @param reason Why. Required.
     */
    @AuraEnabled
    public static void rejectDraft(Id draftId, String reason) {
        if (String.isBlank(reason)) {
            throw refusal('Say why, so it is not drafted again.');
        }
        DraftItem__c d = lockOpenDraft(draftId);
        d.RejectReasonTxt__c = reason.trim().left(REASON_MAX);
        d.RejectedDateTime__c = Datetime.now();
        update d;
    }

    // ── Internals ───────────────────────────────────────────────────────

    // Locks the row so two clicks (or two tabs) cannot both accept it.
    private static DraftItem__c lockOpenDraft(Id draftId) {
        List<DraftItem__c> found = [
            SELECT Id, BatchKeyTxt__c, BriefDescriptionTxt__c, DetailsTxt__c, AcceptanceCriteriaTxt__c,
                   EstimatedHoursNumber__c, SortOrderNumber__c, WaitsOnTxt__c
            FROM DraftItem__c
            WHERE Id = :draftId
              AND OwnerId = :UserInfo.getUserId()
              AND AcceptedDateTime__c = NULL
              AND RejectedDateTime__c = NULL
            WITH SYSTEM_MODE
            FOR UPDATE
        ];
        if (found.isEmpty()) {
            throw refusal('This draft was already decided, or it is not yours.');
        }
        return found[0];
    }

    // Two items that wait on each other could never start, so neither is created.
    private static void refuseCircularWait(DraftItem__c d) {
        Map<String, DraftItem__c> byPosition = loadBatches(new List<DraftItem__c>{ d });
        Set<Id> seen = new Set<Id>();
        List<DraftItem__c> queue = blockersOf(d, byPosition);
        while (!queue.isEmpty()) {
            DraftItem__c next = queue.remove(0);
            if (next.RejectedDateTime__c != null || !seen.add(next.Id)) {
                continue;
            }
            for (DraftItem__c blocker : blockersOf(next, byPosition)) {
                if (blocker.Id == d.Id) {
                    throw refusal('This draft waits on "' + next.BriefDescriptionTxt__c
                        + '", which ends up waiting on this one, so none of them could start. Reject one of them.');
                }
                queue.add(blocker);
            }
        }
    }

    // Every draft in the same batches, by batch + number.
    private static Map<String, DraftItem__c> loadBatches(List<DraftItem__c> drafts) {
        Set<String> keys = new Set<String>();
        for (DraftItem__c d : drafts) {
            if (d.BatchKeyTxt__c != null) {
                keys.add(d.BatchKeyTxt__c);
            }
        }
        Map<String, DraftItem__c> byPosition = new Map<String, DraftItem__c>();
        for (DraftItem__c d : [
            SELECT Id, BatchKeyTxt__c, SortOrderNumber__c, BriefDescriptionTxt__c, WaitsOnTxt__c, WorkItemLookup__c,
                   RejectedDateTime__c
            FROM DraftItem__c
            WHERE BatchKeyTxt__c IN :keys
              AND OwnerId = :UserInfo.getUserId()
              AND SortOrderNumber__c != NULL
            WITH SYSTEM_MODE
        ]) {
            byPosition.put(position(d.BatchKeyTxt__c, d.SortOrderNumber__c), d);
        }
        return byPosition;
    }

    private static List<DraftItem__c> blockersOf(DraftItem__c d, Map<String, DraftItem__c> byPosition) {
        List<DraftItem__c> blockers = new List<DraftItem__c>();
        if (String.isBlank(d.WaitsOnTxt__c)) {
            return blockers;
        }
        for (String part : d.WaitsOnTxt__c.split(',')) {
            String n = part.trim();
            DraftItem__c blocker = n.isNumeric()
                ? byPosition.get(position(d.BatchKeyTxt__c, Decimal.valueOf(n))) : null;
            if (blocker != null && blocker.Id != d.Id && !blockers.contains(blocker)) {
                blockers.add(blocker);
            }
        }
        return blockers;
    }

    private static List<WorkItemDependency__c> dependenciesFor(DraftItem__c accepted) {
        Map<String, DraftItem__c> byPosition = loadBatches(new List<DraftItem__c>{ accepted });
        List<WorkItemDependency__c> links = new List<WorkItemDependency__c>();
        for (DraftItem__c blocker : blockersOf(accepted, byPosition)) {
            if (blocker.WorkItemLookup__c != null) {
                links.add(link(blocker.WorkItemLookup__c, accepted.WorkItemLookup__c));
            }
        }
        for (DraftItem__c other : byPosition.values()) {
            if (other.Id == accepted.Id || other.WorkItemLookup__c == null) {
                continue;
            }
            for (DraftItem__c blocker : blockersOf(other, byPosition)) {
                if (blocker.Id == accepted.Id) {
                    links.add(link(accepted.WorkItemLookup__c, other.WorkItemLookup__c));
                }
            }
        }
        return links;
    }

    private static WorkItemDependency__c link(Id blocking, Id blocked) {
        return new WorkItemDependency__c(
            BlockingWorkItemLookup__c = blocking, BlockedWorkItemLookup__c = blocked, TypePk__c = 'Blocks');
    }

    private static String position(String batchKey, Decimal sortOrder) {
        return batchKey + '#' + sortOrder.intValue();
    }

    // Line breaks and characters like & take more room as rich text, so text
    // that fits the draft may not fit the work item. Say so in plain words.
    private static void refuseTooLong(String label, String plain, Integer max) {
        Integer extra = charactersOver(plain, max);
        if (extra > 0) {
            throw refusal('"' + label + '" is too long for a work item. Line breaks and characters like & count extra. '
                + 'Edit the draft and cut at least ' + extra + ' characters from the end. If you cut elsewhere, it may take a few more. Nothing was changed.');
        }
    }

    // How many typed characters must come off the end for the rest to fit as rich text.
    @TestVisible
    private static Integer charactersOver(String plain, Integer max) {
        if (plain == null || toHtml(plain).length() <= max) {
            return 0;
        }
        Integer fits = 0;
        Integer tooMany = plain.length();
        while (tooMany - fits > 1) {
            Integer middle = (fits + tooMany) / 2;
            if (toHtml(plain.left(middle)).length() <= max) {
                fits = middle;
            } else {
                tooMany = middle;
            }
        }
        return plain.length() - fits;
    }

    // The work item fields are rich text; drafts are plain text.
    private static String toHtml(String plain) {
        return plain == null ? null : plain.escapeHtml4().replace('\r\n', '\n').replace('\n', '<br>');
    }

    private static AuraHandledException refusal(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
