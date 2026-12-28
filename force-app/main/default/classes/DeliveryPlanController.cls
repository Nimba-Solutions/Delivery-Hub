/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Turns a list of steps into a project on the timeline. preview()
 *               works out the dates and saves nothing; createPlan() works them
 *               out the same way and saves the project, its steps and what each
 *               one waits on, all or nothing.
 *
 *               Steps come from the plan builder, or from a batch of the
 *               running user's own drafts, which are then marked accepted.
 *
 *               The project itself carries no hours: totals add up its steps,
 *               and hours on both would count the work twice.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.ExcessiveParameterList')
public with sharing class DeliveryPlanController {

    private static final Integer MAX_STEPS = 100;
    private static final Integer TITLE_MAX = 100;
    private static final Integer MAX_HOURS = 9999;
    private static final Integer MESSAGE_MAX = 200;
    private static final String STAGE_READY_FOR_SIZING = 'Ready for Sizing';

    /** @description One step: as typed, plus the dates worked out for it. */
    public class Step {
        /** @description What has to be done. */
        @AuraEnabled public String title { get; set; }
        /** @description Estimated hours; null when nobody has said. */
        @AuraEnabled public Decimal hours { get; set; }
        /** @description Numbers of the steps that must finish first, counted from 1. */
        @AuraEnabled public List<Integer> waitsOn { get; set; }
        /** @description The draft it came from, if any. */
        @AuraEnabled public Id draftId { get; set; }
        /** @description First working day. */
        @AuraEnabled public Date startDate { get; set; }
        /** @description Last working day. */
        @AuraEnabled public Date endDate { get; set; }
        private String details;
        private String criteria;
    }

    /** @description A whole plan with its dates. */
    public class Plan {
        @AuraEnabled public List<Step> steps;
        @AuraEnabled public Date startDate;
        @AuraEnabled public Date endDate;
        @AuraEnabled public Decimal totalHours = 0;
        @AuraEnabled public Integer withoutHours = 0;
    }

    /** @description How the dates are worked out. */
    public class Options {
        /** @description The day the project starts. */
        @AuraEnabled public Date startDate { get; set; }
        /** @description Hours of work that fit in one day. */
        @AuraEnabled public Decimal hoursPerDay { get; set; }
        /** @description True: steps that don't wait on each other run at the same time. */
        @AuraEnabled public Boolean sideBySide { get; set; }
    }

    /** @description A client to plan for. */
    public class ClientOption {
        @AuraEnabled public String label;
        @AuraEnabled public Id value;
    }

    /**
     * @description Active clients, by name.
     * @return Options for the client picker.
     */
    @AuraEnabled(cacheable=true)
    public static List<ClientOption> getClients() {
        List<ClientOption> options = new List<ClientOption>();
        for (NetworkEntity__c client : [
            SELECT Id, Name FROM NetworkEntity__c
            WHERE EntityTypePk__c IN ('Client', 'Both') AND StatusPk__c = 'Active'
            WITH SYSTEM_MODE ORDER BY Name LIMIT 500
        ]) {
            ClientOption option = new ClientOption();
            option.label = client.Name;
            option.value = client.Id;
            options.add(option);
        }
        return options;
    }

    /**
     * @description Works out the dates. Saves nothing.
     * @param steps The steps, in order. Ignored when batchKey is given.
     * @param batchKey A batch of the running user's open drafts, or null.
     * @param options Start day, hours a day, and whether steps may overlap.
     * @return The plan with a start and end for every step.
     */
    @AuraEnabled
    public static Plan preview(List<Step> steps, String batchKey, Options options) {
        List<Step> all = String.isBlank(batchKey) ? steps : fromDrafts(batchKey, false);
        check(all, options);
        return schedule(all, options);
    }

    /**
     * @description Saves the project, its steps and their links.
     * @param projectName Title of the project.
     * @param clientId Who it is for, or null.
     * @param steps The steps, in order. Ignored when batchKey is given.
     * @param batchKey A batch of the running user's open drafts, or null.
     * @param options Start day, hours a day, and whether steps may overlap.
     * @return Id of the project's work item.
     */
    @AuraEnabled
    public static Id createPlan(
        String projectName, Id clientId, List<Step> steps, String batchKey, Options options
    ) {
        if (String.isBlank(projectName)) {
            throw refusal('Give the project a name.');
        }
        if (projectName.trim().length() > TITLE_MAX) {
            throw refusal('The project name can hold ' + TITLE_MAX + ' characters.');
        }
        List<Step> all = String.isBlank(batchKey) ? steps : fromDrafts(batchKey, true);
        check(all, options);
        Plan plan = schedule(all, options);
        Savepoint sp = Database.setSavepoint();
        try {
            WorkItem__c project = item(projectName.trim(), clientId, plan.startDate, plan.endDate);
            Database.insert(project, AccessLevel.SYSTEM_MODE);
            List<WorkItem__c> items = new List<WorkItem__c>();
            for (Step s : plan.steps) {
                WorkItem__c wi = item(s.title.trim(), clientId, s.startDate, s.endDate);
                wi.ParentWorkItemLookup__c = project.Id;
                wi.EstimatedHoursNumber__c = s.hours;
                wi.DetailsTxt__c = toHtml(s.details);
                wi.AcceptanceCriteriaTxt__c = toHtml(s.criteria);
                wi.SortOrderNumber__c = items.size() + 1;
                items.add(wi);
            }
            Database.insert(items, AccessLevel.SYSTEM_MODE);
            Database.insert(links(plan.steps, items), AccessLevel.SYSTEM_MODE);
            acceptDrafts(plan.steps, items);
            return project.Id;
        } catch (DmlException e) {
            Database.rollback(sp);
            throw refusal('Nothing was created: ' + e.getDmlMessage(0).left(MESSAGE_MAX));
        }
    }

    // ── Dates ───────────────────────────────────────────────────────────

    // Walks the steps in the order they can start. One at a time, each begins the working day after
    // the one before it; side by side, the working day after the last step it waits on.
    private static Plan schedule(List<Step> steps, Options options) {
        Plan plan = new Plan();
        plan.steps = steps;
        plan.startDate = workingDay(options.startDate);
        plan.endDate = plan.startDate;
        Date nextFree = plan.startDate;
        for (Integer i : startOrder(steps)) {
            Step s = steps[i];
            s.startDate = options.sideBySide == true ? plan.startDate : nextFree;
            for (Integer n : waits(s)) {
                Date after = workingDay(steps[n - 1].endDate.addDays(1));
                s.startDate = after > s.startDate ? after : s.startDate;
            }
            s.endDate = addWorkingDays(s.startDate, daysFor(s.hours, options.hoursPerDay) - 1);
            nextFree = workingDay(s.endDate.addDays(1));
            plan.endDate = s.endDate > plan.endDate ? s.endDate : plan.endDate;
            plan.totalHours += s.hours == null ? 0 : s.hours;
            plan.withoutHours += s.hours == null ? 1 : 0;
        }
        return plan;
    }

    // Always the earliest step in the list whose blockers are done. Refuses a circle.
    private static List<Integer> startOrder(List<Step> steps) {
        List<Integer> order = new List<Integer>();
        Set<Integer> done = new Set<Integer>();
        while (order.size() < steps.size()) {
            Integer next;
            for (Integer i = 0; i < steps.size() && next == null; i++) {
                if (!done.contains(i + 1) && done.containsAll(waits(steps[i]))) {
                    next = i;
                }
            }
            if (next == null) {
                List<Integer> stuck = new List<Integer>();
                for (Integer i = 1; i <= steps.size(); i++) {
                    if (!done.contains(i)) {
                        stuck.add(i);
                    }
                }
                throw refusal('Steps ' + String.join(stuck, ', ')
                    + ' wait on each other in a circle, so none of them could start.');
            }
            order.add(next);
            done.add(next + 1);
        }
        return order;
    }

    // A step with no hours still takes a day, so it can be seen.
    private static Integer daysFor(Decimal hours, Decimal hoursPerDay) {
        return hours == null || hours <= 0
            ? 1 : (Integer) (hours / hoursPerDay).round(System.RoundingMode.CEILING);
    }

    private static Date addWorkingDays(Date day, Integer count) {
        Date result = day;
        for (Integer i = 0; i < count; i++) {
            result = workingDay(result.addDays(1));
        }
        return result;
    }

    // The day itself, or the Monday after a weekend. Monday, January 1, 1900 is day 0.
    private static Date workingDay(Date day) {
        Integer weekday = Math.mod(Date.newInstance(1900, 1, 1).daysBetween(day), 7);
        return weekday < 5 ? day : day.addDays(7 - weekday);
    }

    // ── Checks ──────────────────────────────────────────────────────────

    private static void check(List<Step> steps, Options options) {
        if (steps == null || steps.isEmpty()) {
            throw refusal('Add at least one step.');
        }
        if (steps.size() > MAX_STEPS) {
            throw refusal('A plan can hold ' + MAX_STEPS + ' steps. This one has ' + steps.size() + '.');
        }
        if (options == null || options.startDate == null) {
            throw refusal('Pick a start date.');
        }
        if (options.hoursPerDay == null || options.hoursPerDay < 1 || options.hoursPerDay > 24) {
            throw refusal('Hours a day must be between 1 and 24.');
        }
        for (Integer i = 0; i < steps.size(); i++) {
            checkStep(steps[i], i + 1, steps.size());
        }
    }

    private static void checkStep(Step s, Integer n, Integer total) {
        if (String.isBlank(s.title)) {
            throw refusal('Step ' + n + ' has no title.');
        }
        if (s.title.trim().length() > TITLE_MAX) {
            throw refusal('Step ' + n + ': the title can hold ' + TITLE_MAX + ' characters.');
        }
        if (s.hours != null && (s.hours < 0 || s.hours > MAX_HOURS)) {
            throw refusal('Step ' + n + ': hours must be between 0 and ' + MAX_HOURS + '.');
        }
        for (Integer w : waits(s)) {
            if (w == null || w < 1 || w > total) {
                throw refusal('Step ' + n + ' waits on step ' + w + ', which is not in the plan.');
            }
            if (w == n) {
                throw refusal('Step ' + n + ' waits on itself.');
            }
        }
    }

    private static Set<Integer> waits(Step s) {
        return s.waitsOn == null ? new Set<Integer>() : new Set<Integer>(s.waitsOn);
    }

    // ── Records ─────────────────────────────────────────────────────────

    private static WorkItem__c item(String title, Id clientId, Date startDate, Date endDate) {
        return new WorkItem__c(
            BriefDescriptionTxt__c = title,
            ClientNetworkEntityLookup__c = clientId,
            EstimatedStartDevDate__c = startDate,
            EstimatedEndDevDate__c = endDate,
            StageNamePk__c = STAGE_READY_FOR_SIZING,
            StatusPk__c = 'New',
            PriorityPk__c = 'Medium',
            ActivatedDateTime__c = Datetime.now()
        );
    }

    private static List<WorkItemDependency__c> links(List<Step> steps, List<WorkItem__c> items) {
        List<WorkItemDependency__c> found = new List<WorkItemDependency__c>();
        for (Integer i = 0; i < steps.size(); i++) {
            for (Integer n : waits(steps[i])) {
                found.add(new WorkItemDependency__c(BlockingWorkItemLookup__c = items[n - 1].Id,
                    BlockedWorkItemLookup__c = items[i].Id, TypePk__c = 'Blocks'));
            }
        }
        return found;
    }

    private static void acceptDrafts(List<Step> steps, List<WorkItem__c> items) {
        List<DraftItem__c> accepted = new List<DraftItem__c>();
        for (Integer i = 0; i < steps.size(); i++) {
            if (steps[i].draftId != null) {
                accepted.add(new DraftItem__c(Id = steps[i].draftId, WorkItemLookup__c = items[i].Id,
                    AcceptedDateTime__c = Datetime.now()));
            }
        }
        Database.update(accepted, AccessLevel.SYSTEM_MODE);
    }

    // The running user's own open drafts. Waits on a draft that is no longer open are dropped:
    // it was rejected, or it is already a work item of its own.
    private static List<Step> fromDrafts(String batchKey, Boolean toAccept) {
        List<DraftItem__c> drafts = toAccept ? lockDrafts(batchKey) : [
            SELECT Id, BriefDescriptionTxt__c, EstimatedHoursNumber__c, SortOrderNumber__c, WaitsOnTxt__c
            FROM DraftItem__c
            WHERE BatchKeyTxt__c = :batchKey AND OwnerId = :UserInfo.getUserId()
              AND AcceptedDateTime__c = NULL AND RejectedDateTime__c = NULL
            WITH SYSTEM_MODE ORDER BY SortOrderNumber__c LIMIT 200
        ];
        Map<String, Integer> placeByNumber = new Map<String, Integer>();
        for (Integer i = 0; i < drafts.size(); i++) {
            placeByNumber.put(String.valueOf(drafts[i].SortOrderNumber__c?.intValue()), i + 1);
        }
        List<Step> steps = new List<Step>();
        for (DraftItem__c d : drafts) {
            Step s = new Step();
            s.title = d.BriefDescriptionTxt__c;
            s.hours = d.EstimatedHoursNumber__c;
            s.draftId = d.Id;
            s.waitsOn = new List<Integer>();
            for (String part : String.isBlank(d.WaitsOnTxt__c) ? new List<String>() : d.WaitsOnTxt__c.split(',')) {
                Integer place = placeByNumber.get(part.trim());
                if (place != null && place != steps.size() + 1) {
                    s.waitsOn.add(place);
                }
            }
            if (toAccept) {
                s.details = d.DetailsTxt__c;
                s.criteria = d.AcceptanceCriteriaTxt__c;
            }
            steps.add(s);
        }
        return steps;
    }

    // Locked so two clicks can't make the project twice.
    private static List<DraftItem__c> lockDrafts(String batchKey) {
        List<DraftItem__c> drafts = [
            SELECT Id, BriefDescriptionTxt__c, EstimatedHoursNumber__c, SortOrderNumber__c, WaitsOnTxt__c,
                   DetailsTxt__c, AcceptanceCriteriaTxt__c
            FROM DraftItem__c
            WHERE BatchKeyTxt__c = :batchKey AND OwnerId = :UserInfo.getUserId()
              AND AcceptedDateTime__c = NULL AND RejectedDateTime__c = NULL
            WITH SYSTEM_MODE LIMIT 200 FOR UPDATE
        ];
        Map<Decimal, List<DraftItem__c>> byNumber = new Map<Decimal, List<DraftItem__c>>();
        for (DraftItem__c d : drafts) {
            Decimal n = d.SortOrderNumber__c == null ? MAX_HOURS : d.SortOrderNumber__c;
            if (!byNumber.containsKey(n)) {
                byNumber.put(n, new List<DraftItem__c>());
            }
            byNumber.get(n).add(d);
        }
        List<Decimal> numbers = new List<Decimal>(byNumber.keySet());
        numbers.sort();
        List<DraftItem__c> ordered = new List<DraftItem__c>();
        for (Decimal n : numbers) {
            ordered.addAll(byNumber.get(n));
        }
        return ordered;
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
