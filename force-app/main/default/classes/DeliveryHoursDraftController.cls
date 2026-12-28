/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Suggested hours, drafted from the work itself, waiting for the
 *               person running the work. Backs the "Suggested hours" card on
 *               the Billing tab.
 *
 *               A suggestion is NOT logged hours. It lives in HoursDraft__c,
 *               which is private, so clients never see a guess and it never
 *               counts against approved hours. Accepting loads it through
 *               DeliveryHoursLoadService. What it was based on stays here.
 *
 *               Every method checks for an admin and filters on the owner:
 *               hiding the card is not a control.
 *
 *               SOQL is WITH SYSTEM_MODE per CLAUDE.md (WITH USER_MODE breaks
 *               in namespaced package test context).
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.ExcessiveParameterList')
public with sharing class DeliveryHoursDraftController {

    /** The most lines shown and accepted at once. */
    private static final Integer MAX_LINES = 200;
    private static final Integer TEXT_MAX = 255;

    /**
     * @description One suggested line.
     */
    public class DraftDTO {
        @AuraEnabled public Id draftId;
        @AuraEnabled public Id workItemId;
        @AuraEnabled public String itemLabel;
        @AuraEnabled public Date workDate;
        @AuraEnabled public Decimal hours;
        @AuraEnabled public String description;
        @AuraEnabled public String basis;
        @AuraEnabled public String sourceLabel;
        /** ready, held, bad or already: what accepting it now would do. */
        @AuraEnabled public String status;
        @AuraEnabled public String reason;
        /** It can load, but goes past the approved hours. */
        @AuraEnabled public String warning;
    }

    /**
     * @description The open suggestions, and how many more there are than fit.
     */
    public class DraftList {
        @AuraEnabled public List<DraftDTO> rows = new List<DraftDTO>();
        @AuraEnabled public Integer total;
    }

    /**
     * @description What accepting did. Lines not loaded stay open.
     */
    public class LoadResult {
        @AuraEnabled public Integer loadedLines = 0;
        @AuraEnabled public Decimal loadedHours = 0;
        @AuraEnabled public Integer alreadyLoaded = 0;
        /** Reason by draft id, for every line that was not loaded. */
        @AuraEnabled public Map<Id, String> notLoaded = new Map<Id, String>();
        /** One sentence per item now past its approved hours, worked out after loading. */
        @AuraEnabled public List<String> overApproved = new List<String>();
    }

    /**
     * @description Whether the Billing tab is for this person.
     * @return true for a Delivery Hub admin.
     */
    @AuraEnabled(cacheable=true)
    public static Boolean canSeeBilling() {
        return DeliveryAccessService.isAdmin();
    }

    /**
     * @description The running user's open suggestions, oldest day first.
     * @return Up to 200 lines, each with what accepting it would do.
     */
    @AuraEnabled(cacheable=true)
    public static DraftList getOpenDrafts() {
        requireAdmin();
        List<HoursDraft__c> drafts = [
            SELECT Id, WorkItemLookup__c, WorkItemLookup__r.Name, WorkItemLookup__r.BriefDescriptionTxt__c,
                   ItemHintTxt__c, WorkDateDate__c, HoursNumber__c, DescriptionTxt__c, BasisTxt__c,
                   SourceLabelTxt__c, WorkKeyTxt__c
            FROM HoursDraft__c
            WHERE OwnerId = :UserInfo.getUserId()
              AND AcceptedDateTime__c = NULL
              AND RejectedDateTime__c = NULL
            WITH SYSTEM_MODE
            ORDER BY WorkDateDate__c ASC NULLS FIRST, Name
            LIMIT :MAX_LINES
        ];
        List<DeliveryHoursLoadService.Line> lines = linesFor(drafts, false);
        DeliveryHoursLoadService.check(lines);
        DeliveryHoursLoadService.warn(lines);
        DraftList out = new DraftList();
        for (Integer i = 0; i < drafts.size(); i++) {
            out.rows.add(toRow(drafts[i], lines[i]));
        }
        out.total = drafts.size() < MAX_LINES ? drafts.size() : [
            SELECT COUNT() FROM HoursDraft__c
            WHERE OwnerId = :UserInfo.getUserId()
              AND AcceptedDateTime__c = NULL AND RejectedDateTime__c = NULL
            WITH SYSTEM_MODE
        ];
        return out;
    }

    /**
     * @description Loads the chosen lines as approved hours. Good lines go in;
     *              the rest stay open and are named with the reason.
     * @param draftIds The lines.
     * @param evenIfTwin true when the person saw the look-alike and wants the
     *        line anyway.
     * @return What was loaded and what was not.
     */
    @AuraEnabled
    public static LoadResult acceptDrafts(List<Id> draftIds, Boolean evenIfTwin) {
        requireAdmin();
        List<HoursDraft__c> drafts = lockOpen(draftIds);
        if (drafts.isEmpty()) {
            throw refusal('These lines were already decided, or they are not yours. Refresh to see what is left.');
        }
        List<DeliveryHoursLoadService.Line> lines = linesFor(drafts, evenIfTwin == true);
        DeliveryHoursLoadService.load(lines);
        LoadResult result = new LoadResult();
        List<HoursDraft__c> finished = new List<HoursDraft__c>();
        for (Integer i = 0; i < lines.size(); i++) {
            DeliveryHoursLoadService.Line l = lines[i];
            if (l.status == DeliveryHoursLoadService.LOADED) {
                result.loadedLines++;
                result.loadedHours += l.hours;
            } else if (l.status == DeliveryHoursLoadService.ALREADY) {
                result.alreadyLoaded++;
            } else {
                result.notLoaded.put(drafts[i].Id, l.reason);
                continue;
            }
            finished.add(new HoursDraft__c(
                Id = drafts[i].Id, AcceptedDateTime__c = Datetime.now(), WorkLogLookup__c = l.workLogId));
        }
        Database.update(finished, AccessLevel.SYSTEM_MODE);
        result.overApproved = DeliveryHoursLoadService.overAfterLoad(lines);
        return result;
    }

    /**
     * @description Changes a line before it is accepted.
     * @param draftId The line.
     * @param workItemId Work item, or null when still unknown.
     * @param workDate The day.
     * @param hours The hours.
     * @param description What was done. Clients can read it once accepted.
     */
    @AuraEnabled
    public static void saveDraft(Id draftId, Id workItemId, Date workDate, Decimal hours, String description) {
        requireAdmin();
        if (description != null && description.length() > TEXT_MAX) {
            throw refusal('"What was done" can hold 255 characters.');
        }
        if (hours != null && hours > DeliveryHoursLoadService.MAX_HOURS_A_DAY) {
            throw refusal('That is more than 24 hours in one day.');
        }
        if (lockOpen(new List<Id>{ draftId }).isEmpty()) {
            throw refusal('This line was already decided, or it is not yours.');
        }
        Database.update(new HoursDraft__c(
            Id = draftId,
            WorkItemLookup__c = workItemId,
            WorkDateDate__c = workDate,
            HoursNumber__c = hours,
            DescriptionTxt__c = description
        ), AccessLevel.SYSTEM_MODE);
    }

    /**
     * @description Rejects a line. It creates nothing, and the same work is not
     *              suggested again.
     * @param draftId The line.
     */
    @AuraEnabled
    public static void rejectDraft(Id draftId) {
        requireAdmin();
        if (lockOpen(new List<Id>{ draftId }).isEmpty()) {
            throw refusal('This line was already decided, or it is not yours.');
        }
        Database.update(new HoursDraft__c(Id = draftId, RejectedDateTime__c = Datetime.now()), AccessLevel.SYSTEM_MODE);
    }

    // ── Internals ───────────────────────────────────────────────────────

    // Locks the rows so two clicks (or two tabs) cannot both decide them.
    private static List<HoursDraft__c> lockOpen(List<Id> draftIds) {
        return [
            SELECT Id, WorkItemLookup__c, WorkDateDate__c, HoursNumber__c, DescriptionTxt__c, WorkKeyTxt__c
            FROM HoursDraft__c
            WHERE Id IN :draftIds
              AND OwnerId = :UserInfo.getUserId()
              AND AcceptedDateTime__c = NULL
              AND RejectedDateTime__c = NULL
            WITH SYSTEM_MODE
            LIMIT :MAX_LINES
            FOR UPDATE
        ];
    }

    private static List<DeliveryHoursLoadService.Line> linesFor(List<HoursDraft__c> drafts, Boolean evenIfTwin) {
        List<DeliveryHoursLoadService.Line> lines = new List<DeliveryHoursLoadService.Line>();
        for (HoursDraft__c d : drafts) {
            DeliveryHoursLoadService.Line l = new DeliveryHoursLoadService.Line();
            // Not a one-line choice: Apex would type it as an Id and refuse a key that isn't one.
            l.key = d.Id;
            if (String.isNotBlank(d.WorkKeyTxt__c)) {
                l.key = d.WorkKeyTxt__c;
            }
            l.workItemId = d.WorkItemLookup__c;
            l.workDate = d.WorkDateDate__c;
            l.hours = d.HoursNumber__c;
            l.note = d.DescriptionTxt__c;
            l.evenIfTwin = evenIfTwin;
            lines.add(l);
        }
        return lines;
    }

    private static DraftDTO toRow(HoursDraft__c d, DeliveryHoursLoadService.Line l) {
        DraftDTO row = new DraftDTO();
        row.draftId = d.Id;
        row.workItemId = d.WorkItemLookup__c;
        if (d.WorkItemLookup__c != null) {
            row.itemLabel = String.isBlank(d.WorkItemLookup__r.BriefDescriptionTxt__c)
                ? d.WorkItemLookup__r.Name : d.WorkItemLookup__r.BriefDescriptionTxt__c;
        } else {
            row.itemLabel = String.isBlank(d.ItemHintTxt__c) ? '(no item)' : '(no item) ' + d.ItemHintTxt__c;
        }
        row.workDate = d.WorkDateDate__c;
        row.hours = d.HoursNumber__c;
        row.description = d.DescriptionTxt__c;
        row.basis = d.BasisTxt__c;
        row.sourceLabel = d.SourceLabelTxt__c;
        row.status = l.status;
        row.reason = l.reason;
        row.warning = l.warning;
        return row;
    }

    private static void requireAdmin() {
        if (!DeliveryAccessService.isAdmin()) {
            throw refusal('Only a Delivery Hub admin can see or change suggested hours.');
        }
    }

    private static AuraHandledException refusal(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
