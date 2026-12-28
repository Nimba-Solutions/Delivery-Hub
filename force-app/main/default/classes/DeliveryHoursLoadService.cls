/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Loads a list of accepted hours into WorkLog__c, once.
 *
 *               Every line gets an answer: loaded, already loaded, held (it
 *               looks like hours logged another way) or bad, with the reason in
 *               plain words. One bad line never stops the good ones and no line
 *               is dropped silently.
 *
 *               "Once" rests on WorkLog__c.LoadKeyTxt__c, which is unique in
 *               the database, so two tabs or two list imports cannot both win.
 *
 *               Callers check who is asking (DeliveryHoursDraftController).
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public with sharing class DeliveryHoursLoadService {

    /** Answers a line can get. */
    public static final String LOADED = 'loaded';
    public static final String READY = 'ready';
    public static final String ALREADY = 'already';
    public static final String HELD = 'held';
    public static final String BAD = 'bad';

    public static final Integer MAX_HOURS_A_DAY = 24;
    private static final Integer TEXT_MAX = 255;

    /**
     * @description One line of a list, with its answer.
     */
    public class Line {
        /** Identifies the work behind the line. The same key is loaded once. */
        public String key;
        public Id workItemId;
        public Date workDate;
        public Decimal hours;
        public String note;
        /** The person saw the look-alike and wants the line anyway. */
        public Boolean evenIfTwin = false;
        public String status;
        public String reason;
        /** Good to load, but worth knowing first: it goes past the approved hours. */
        public String warning;
        public Id workLogId;

        private void answer(String status, String reason) {
            this.status = status;
            this.reason = reason;
        }
    }

    /**
     * @description Works out what would happen to each line. Changes nothing.
     * @param lines The lines; status, reason and workLogId are filled in.
     */
    public static void check(List<Line> lines) {
        Set<Id> itemIds = new Set<Id>();
        Set<Date> days = new Set<Date>();
        Set<String> keys = new Set<String>();
        for (Line l : lines) {
            itemIds.add(l.workItemId);
            days.add(l.workDate);
            keys.add(l.key);
        }
        Set<Id> realItems = new Map<Id, WorkItem__c>(
            [SELECT Id FROM WorkItem__c WHERE Id IN :itemIds WITH SYSTEM_MODE]).keySet();
        Map<String, Id> logByKey = new Map<String, Id>();
        Map<String, String> twinByShape = new Map<String, String>();
        for (WorkLog__c wl : [
            SELECT Id, LoadKeyTxt__c, WorkItemLookup__c, WorkDateDate__c, HoursLoggedNumber__c, WorkDescriptionTxt__c
            FROM WorkLog__c
            WHERE (LoadKeyTxt__c IN :keys AND LoadKeyTxt__c != NULL)
               OR (WorkItemLookup__c IN :realItems AND WorkDateDate__c IN :days
                   AND (StatusPk__c = NULL OR StatusPk__c != 'Rejected'))
            WITH SYSTEM_MODE
        ]) {
            if (wl.LoadKeyTxt__c != null) {
                logByKey.put(wl.LoadKeyTxt__c.toLowerCase(), wl.Id);
            }
            twinByShape.put(shape(wl.WorkItemLookup__c, wl.WorkDateDate__c, wl.HoursLoggedNumber__c),
                'already logged' + (String.isBlank(wl.WorkDescriptionTxt__c) ? '' : ' as "' + wl.WorkDescriptionTxt__c + '"'));
        }
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        Set<String> seenKeys = new Set<String>();
        for (Line l : lines) {
            String problem = problemWith(l, realItems, settings);
            String key = l.key.toLowerCase();
            if (logByKey.containsKey(key) || seenKeys.contains(key)) {
                l.workLogId = logByKey.get(key);
                l.answer(ALREADY, 'These hours are already loaded.');
                continue;
            }
            if (problem != null) {
                l.answer(BAD, problem);
                continue;
            }
            String shape = shape(l.workItemId, l.workDate, l.hours);
            if (twinByShape.containsKey(shape) && l.evenIfTwin != true) {
                l.answer(HELD, 'The same item, day and hours are ' + twinByShape.get(shape) + '.');
                continue;
            }
            seenKeys.add(key);
            twinByShape.put(shape, 'on another line in this list'
                + (String.isBlank(l.note) ? '' : ': "' + l.note + '"'));
            l.answer(READY, null);
        }
    }

    /**
     * @description Says which lines would take their item past its approved
     *              hours, or have none approved. A warning never stops a line.
     *              Call after check(). Lines on one item add up, in list order.
     * @param lines Checked lines; warning is filled in.
     */
    public static void warn(List<Line> lines) {
        Set<Id> itemIds = new Set<Id>();
        for (Line l : lines) {
            itemIds.add(l.workItemId);
        }
        Map<Id, WorkItem__c> items = new Map<Id, WorkItem__c>([
            SELECT Id, ClientPreApprovedHoursNumber__c FROM WorkItem__c WHERE Id IN :itemIds WITH SYSTEM_MODE]);
        Map<Id, Decimal> used = DeliveryWorkCapEnforcementService.loggedHours(items.keySet());
        for (Line l : lines) {
            if (l.status != READY && l.status != HELD) {
                continue;
            }
            Decimal before = used.containsKey(l.workItemId) ? used.get(l.workItemId) : 0;
            l.warning = overText('This takes the item to', before + l.hours, items.get(l.workItemId));
            if (l.status == READY) {
                used.put(l.workItemId, before + l.hours);
            }
        }
    }

    /**
     * @description After loading: the items that now stand past their approved
     *              hours, or have none approved.
     * @param lines Lines that went through load().
     * @return One sentence per item; empty when all are covered.
     */
    public static List<String> overAfterLoad(List<Line> lines) {
        Set<Id> itemIds = new Set<Id>();
        for (Line l : lines) {
            if (l.status == LOADED) {
                itemIds.add(l.workItemId);
            }
        }
        List<String> notes = new List<String>();
        Map<Id, Decimal> used = DeliveryWorkCapEnforcementService.loggedHours(itemIds);
        for (WorkItem__c wi : [
            SELECT Id, Name, BriefDescriptionTxt__c, ClientPreApprovedHoursNumber__c
            FROM WorkItem__c WHERE Id IN :itemIds WITH SYSTEM_MODE ORDER BY Name
        ]) {
            String text = overText('Now at', used.get(wi.Id), wi);
            if (text != null) {
                notes.add((String.isBlank(wi.BriefDescriptionTxt__c) ? wi.Name : wi.BriefDescriptionTxt__c) + ': ' + text);
            }
        }
        return notes;
    }

    private static String overText(String lead, Decimal total, WorkItem__c item) {
        Decimal approved = item.ClientPreApprovedHoursNumber__c;
        if (approved == null || approved <= 0) {
            return 'No hours are approved for this item yet.';
        }
        return total <= approved ? null
            : lead + ' ' + plain(total) + ' hours used, past the ' + plain(approved) + ' approved.';
    }

    private static String plain(Decimal n) {
        return n.stripTrailingZeros().toPlainString();
    }

    /**
     * @description Loads every good line as approved hours.
     * @param lines The lines; status, reason and workLogId are filled in.
     */
    public static void load(List<Line> lines) {
        check(lines);
        List<Line> good = new List<Line>();
        Set<Id> itemIds = new Set<Id>();
        for (Line l : lines) {
            if (l.status == READY) {
                good.add(l);
                itemIds.add(l.workItemId);
            }
        }
        if (good.isEmpty()) {
            return;
        }
        List<WorkRequest__c> made = new List<WorkRequest__c>();
        Map<Id, Id> requestByItem = DeliveryWorkItemTriggerHandler.ensureLogRequestIds(itemIds, made);
        List<Line> sent = new List<Line>();
        List<WorkLog__c> logs = new List<WorkLog__c>();
        for (Line l : good) {
            Id requestId = requestByItem.get(l.workItemId);
            if (requestId == null) {
                l.answer(BAD, DeliveryWorkItemTriggerHandler.NO_ENTITY_FOR_LOG);
                continue;
            }
            sent.add(l);
            logs.add(logFor(l, requestId));
        }
        List<Database.SaveResult> saved = Database.insert(logs, false, AccessLevel.SYSTEM_MODE);
        Set<Id> used = new Set<Id>();
        for (Integer i = 0; i < saved.size(); i++) {
            Line l = sent[i];
            if (saved[i].isSuccess()) {
                l.workLogId = saved[i].getId();
                l.answer(LOADED, null);
                used.add(l.workItemId);
            } else if (saved[i].getErrors()[0].getStatusCode() == StatusCode.DUPLICATE_VALUE) {
                l.answer(ALREADY, 'These hours are already loaded.');
            } else {
                l.answer(BAD, saved[i].getErrors()[0].getMessage());
            }
        }
        // A request made for hours that then failed would be an empty leftover.
        List<WorkRequest__c> leftovers = new List<WorkRequest__c>();
        for (WorkRequest__c req : made) {
            if (!used.contains(req.WorkItemId__c)) {
                leftovers.add(req);
            }
        }
        Database.delete(leftovers, AccessLevel.SYSTEM_MODE);
    }

    private static WorkLog__c logFor(Line l, Id requestId) {
        WorkLog__c wl = new WorkLog__c(
            RequestId__c = requestId,
            WorkItemLookup__c = l.workItemId,
            HoursLoggedNumber__c = l.hours,
            WorkDateDate__c = l.workDate,
            WorkDescriptionTxt__c = l.note == null ? null : l.note.left(TEXT_MAX),
            StatusPk__c = 'Approved',
            LoadKeyTxt__c = l.key
        );
        DeliveryTimeLoggerController.stampApproval(wl);
        return wl;
    }

    private static String problemWith(Line l, Set<Id> realItems, DeliveryHubSettings__c settings) {
        if (l.workItemId == null) {
            return 'Choose the work item first.';
        }
        if (!realItems.contains(l.workItemId)) {
            return 'That work item no longer exists. Choose another.';
        }
        if (l.hours == null || l.hours <= 0) {
            return 'Enter the hours first.';
        }
        if (l.hours > MAX_HOURS_A_DAY) {
            return 'That is more than 24 hours in one day.';
        }
        if (l.workDate == null) {
            return 'Enter the day first.';
        }
        if (l.workDate > Date.today()) {
            return 'That day has not happened yet.';
        }
        return DeliveryWorkLogTriggerHandler.lockedReason(l.workDate, settings);
    }

    private static String shape(Id workItemId, Date workDate, Decimal hours) {
        return workItemId + '|' + workDate + '|' + (hours == null ? null : hours.setScale(2).toPlainString());
    }
}
