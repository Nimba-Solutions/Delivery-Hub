/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description An advanced service to calculate and update dynamic ETAs for WorkItem__c records.
 * This service implements a simulation engine based on developer availability, work item priority, and workload.
 * It is designed to be called from LWC, Triggers (via Queueable), or on a nightly schedule.
 *
 * @version 2.1
 * @author Cloud Nimbus LLC
 * @date July 22, 2025
 */
@SuppressWarnings('PMD.AvoidGlobalModifier')
global with sharing class DeliveryWorkItemETAService {

    /**
     * @description Stages carrying no remaining schedulable effort (CMT-driven
     * cross-type terminal union + 'Deployed to Prod'): excluded from the
     * simulation queue and treated as resolved when evaluating blockers.
     */
    private static Set<String> effortTerminalStages {
        get {
            if (effortTerminalStages == null) {
                effortTerminalStages = DeliveryWorkflowConfigService.getAllEffortTerminalStageValues();
            }
            return effortTerminalStages;
        }
        set;
    }

    // #################################################################################
    // SECTION 1: LWC Integration & DTOs
    // #################################################################################

    /**
     * @description Public method callable from Lightning Web Components.
     * Triggers a synchronous, real-time recalculation of all work item ETAs and returns the fresh results.
     * @param numberOfDevs (Not Used) This parameter is maintained for LWC compatibility but the calculation now uses actual User records flagged as developers.
     * @param prioritizedWorkItemIds A list of Work Item IDs to be placed at the very top of the queue, overriding all other sorting logic.
     * @return ETAResult A wrapper object containing the list of calculated work item ETAs.
     */
    @AuraEnabled
    @SuppressWarnings('PMD.ApexCRUDViolation')
    // <<< FIX 1: Changed parameter from Set<Id> to List<Id> which is supported by AuraEnabled.
    global static ETAResult getWorkItemETAsWithPriority(Integer numberOfDevs, List<Id> prioritizedWorkItemIds) {
        return getWorkItemETAsWithPriorityForType(numberOfDevs, prioritizedWorkItemIds, null);
    }

    /**
     * @description Public method callable from Lightning Web Components.
     * Triggers a synchronous, real-time recalculation of work item ETAs for a specific workflow type
     * and returns the fresh results.
     * @param numberOfDevs (Not Used) This parameter is maintained for LWC compatibility but the calculation now uses actual User records flagged as developers.
     * @param prioritizedWorkItemIds A list of Work Item IDs to be placed at the very top of the queue, overriding all other sorting logic.
     * @param workflowType DeveloperName of the WorkflowType__mdt record. Defaults to 'Software_Delivery' when blank/null.
     * @return ETAResult A wrapper object containing the list of calculated work item ETAs.
     */
    @AuraEnabled
    @SuppressWarnings('PMD.ApexCRUDViolation')
    global static ETAResult getWorkItemETAsWithPriorityForType(Integer numberOfDevs, List<Id> prioritizedWorkItemIds, String workflowType) {
        ETAResult result = new ETAResult();
        result.workItems = new List<WorkItemETADTO>();
        result.pushedBackWorkItemNumbers = new List<String>(); // Compatibility with original LWC structure

        try {
            String resolvedType = String.isBlank(workflowType) ? 'Software_Delivery' : workflowType;
            ETACalculator calculator = new ETACalculator(prioritizedWorkItemIds, resolvedType);
            calculator.execute();

            Set<Id> processedIds = calculator.getProcessedWorkItemIds();

            List<WorkItem__c> queriedWorkItems = [
                SELECT Id, ProjectedUATReadyDate__c, DeveloperLookup__c,
                       DeveloperDaysSizeNumber__c, StageNamePk__c
                FROM WorkItem__c
                WHERE Id IN :processedIds
            ];
            for (WorkItem__c wi : queriedWorkItems) {
                result.workItems.add(toDto(wi, wi.ProjectedUATReadyDate__c));
            }
            addConfidence(result, queriedWorkItems);
        } catch (Exception e) {
            throw new AuraHandledException('Error calculating ETAs: ' + e.getMessage());
        }

        return result;
    }

    /**
     * @description The dates already saved on open work items. Writes nothing,
     *              so a screen can call it every time it opens.
     *              A date committed on the timeline wins over a calculated one.
     * @return One entry per open item that has a date.
     */
    @AuraEnabled
    public static ETAResult getStoredETAs() {
        ETAResult result = new ETAResult();
        result.workItems = new List<WorkItemETADTO>();
        result.pushedBackWorkItemNumbers = new List<String>();
        List<WorkItem__c> dated = new List<WorkItem__c>();
        for (WorkItem__c wi : [
            SELECT Id, ProjectedUATReadyDate__c, CalculatedETADate__c, EstimatedEndDevDate__c,
                   DeveloperLookup__c, DeveloperDaysSizeNumber__c, StageNamePk__c
            FROM WorkItem__c
            WHERE ActivatedDateTime__c != null
              AND StageNamePk__c NOT IN :DeliveryWorkItemETAService.effortTerminalStages
            WITH SYSTEM_MODE
            LIMIT 10000
        ]) {
            Boolean isCommitted = wi.CalculatedETADate__c != null && wi.CalculatedETADate__c == wi.EstimatedEndDevDate__c;
            Date eta = isCommitted || wi.ProjectedUATReadyDate__c == null ? wi.EstimatedEndDevDate__c : wi.ProjectedUATReadyDate__c;
            if (eta != null) {
                result.workItems.add(toDto(wi, eta));
                dated.add(wi);
            }
        }
        addConfidence(result, dated);
        return result;
    }

    private static WorkItemETADTO toDto(WorkItem__c wi, Date eta) {
        WorkItemETADTO dto = new WorkItemETADTO();
        dto.workItemId = wi.Id;
        dto.calculatedETA = eta;
        return dto;
    }

    // Fills in confidence. The items are in the same order as the entries.
    private static void addConfidence(ETAResult result, List<WorkItem__c> items) {
        Set<Id> itemIds = new Map<Id, WorkItem__c>(items).keySet();
        Set<Id> blockedIds = new Set<Id>();
        for (WorkItemDependency__c dep : [
            SELECT BlockedWorkItemLookup__c FROM WorkItemDependency__c
            WHERE BlockedWorkItemLookup__c IN :itemIds
            AND TypePk__c IN ('Blocks', NULL)
            AND BlockingWorkItemLookup__c NOT IN (
                SELECT Id FROM WorkItem__c WHERE StageNamePk__c IN :DeliveryWorkItemETAService.effortTerminalStages
            )
            WITH SYSTEM_MODE
        ]) {
            blockedIds.add(dep.BlockedWorkItemLookup__c);
        }
        Set<String> activeDevStages = new Set<String>{'In Development', 'In Code Review', 'In QA'};
        for (Integer i = 0; i < items.size(); i++) {
            result.workItems[i].confidencePercent = calculateConfidence(items[i], activeDevStages, blockedIds);
        }
    }

    /**
     * @description Data Transfer Object (DTO) to send results back to the LWC.
     */
    global class ETAResult {
        /** @description List of work items with calculated ETA data. */
        @AuraEnabled public List<WorkItemETADTO> workItems { get; set; }
        /** @description Work item numbers that were pushed back during calculation. */
        @AuraEnabled public List<String> pushedBackWorkItemNumbers { get; set; }
    }

    /** @description DTO containing ETA calculation results for a single work item. */
    global class WorkItemETADTO {
        /** @description Salesforce Id of the work item. */
        @AuraEnabled public Id workItemId { get; set; }
        /** @description Calculated estimated completion date. */
        @AuraEnabled public Date calculatedETA { get; set; }
        /** @description Confidence percentage (0-100) based on data completeness. */
        @AuraEnabled public Integer confidencePercent { get; set; }
    }


    // Constants moved to outer class level (Apex does not allow static in inner classes)
    private static final Integer DEFAULT_UAT_BUFFER_DAYS = 5;
    private static final Map<String, Decimal> DEFAULT_PRIORITY_WEIGHTS = new Map<String, Decimal>{
        'High' => 1, 'Medium' => 2, 'Low' => 3
    };

    /**
     * @description Calculates a confidence score (0-100) for an ETA estimate based on data completeness.
     * Each factor contributes 25%: developer assigned, effort estimated, active development, no blockers.
     * @param wi The work item record
     * @param activeDevStages Set of stage values considered active development
     * @param blockedIds Set of work item IDs that have unresolved blocking dependencies
     * @return Integer confidence percentage 0-100
     */
    @TestVisible
    private static Integer calculateConfidence(WorkItem__c wi, Set<String> activeDevStages, Set<Id> blockedIds) {
        Integer score = 0;
        if (wi.DeveloperLookup__c != null) { score += 25; }
        if (wi.DeveloperDaysSizeNumber__c != null && wi.DeveloperDaysSizeNumber__c > 0) { score += 25; }
        if (activeDevStages.contains(wi.StageNamePk__c)) { score += 25; }
        if (!blockedIds.contains(wi.Id)) { score += 25; }
        return score;
    }

    // #################################################################################
    // SECTION 2: Asynchronous Job Implementations
    // #################################################################################

    /**
     * @description Queueable job to run the ETA calculation asynchronously.
     * This should be called from a trigger on WorkItem__c when relevant fields change.
     */
    public class RecalculateAllETAsQueueable implements Queueable {
        private final String workflowType;

        /**
         * @description Constructs the queueable with the default workflow type ('Software_Delivery').
         */
        public RecalculateAllETAsQueueable() {
            this.workflowType = 'Software_Delivery';
        }

        /**
         * @description Constructs the queueable with a specific workflow type.
         * @param workflowType DeveloperName of the WorkflowType__mdt record.
         */
        public RecalculateAllETAsQueueable(String workflowType) {
            this.workflowType = String.isBlank(workflowType) ? 'Software_Delivery' : workflowType;
        }

        /**
         * @description Executes the ETA recalculation asynchronously with no prioritized items.
         * @param context The queueable context provided by the platform
         */
        public void execute(QueueableContext context) {
            ETACalculator calculator = new ETACalculator(null, this.workflowType);
            calculator.execute();
        }
    }

    /**
     * @description Schedulable job to run a full recalculation nightly, ensuring data consistency.
     */
    public class NightlyRecalculation implements Schedulable {
        /**
         * @description Enqueues the ETA recalculation queueable on a nightly schedule.
         * @param sc The schedulable context provided by the platform
         */
        public void execute(SchedulableContext sc) {
            // We enqueue the queueable from the scheduler to ensure it has its own governor limits
            // and to handle any potential callout limitations if they are added in the future.
            System.enqueueJob(new RecalculateAllETAsQueueable());
        }
    }


    // #################################################################################
    // SECTION 3: The Core Calculation Engine
    // #################################################################################

    /**
     * @description Private inner class containing the main ETA simulation logic.
     * Stage categorization is derived from WorkflowStage__mdt.PhaseTxt__c:
     *   Planning → pre-development, Development → active development.
     */
    @TestVisible
    @SuppressWarnings('PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
    private inherited sharing class ETACalculator {
        private Set<String> preDevStages;
        private Set<String> activeDevStages;
        private Map<String, Decimal> priorityWeights;
        private Integer uatBufferDays;
        private final Set<Id> prioritizedWorkItemIds;
        private Set<Id> processedWorkItemIds;
        private final String workflowType;

        /**
         * @description Constructs the ETACalculator with an optional list of prioritized work item IDs
         * and a workflow type whose CMT stages drive the calculation.
         * @param prioritizedIds Work item IDs to prioritize at the top of the queue, or null for default ordering
         * @param workflowType DeveloperName of the WorkflowType__mdt record (e.g. 'Software_Delivery')
         */
        public ETACalculator(List<Id> prioritizedIds, String workflowType) {
            this.prioritizedWorkItemIds = (prioritizedIds == null) ? new Set<Id>() : new Set<Id>(prioritizedIds);
            this.processedWorkItemIds = new Set<Id>();
            this.workflowType = String.isBlank(workflowType) ? 'Software_Delivery' : workflowType;
        }

        /**
         * @description Returns the set of work item IDs that were processed during the ETA calculation.
         * @return Set of WorkItem__c IDs that received ETA updates
         */
        public Set<Id> getProcessedWorkItemIds() {
            return this.processedWorkItemIds;
        }

        /**
         * @description Main method that executes the entire ETA calculation process.
         */
        @SuppressWarnings('PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
        public void execute() {
            // --- Phase 1: Initialization from WorkflowStage__mdt ---
            loadStageConfiguration();

            Map<Id, User> developers = loadResources();
            List<WorkItem__c> allWorkItems = loadWorkItems();

            Map<Id, Date> devNextAvailableDate = new Map<Id, Date>();
            for (Id devId : developers.keySet()) {
                devNextAvailableDate.put(devId, Date.today());
            }

            // --- Phase 2: Triage & Queuing ---
            List<WorkItemWrapper> masterQueue = buildAndSortQueue(allWorkItems, developers.keySet());

            // --- Phase 3: The Simulation Loop ---
            List<WorkItem__c> workItemsToUpdate = new List<WorkItem__c>();

            for (WorkItemWrapper wrapper : masterQueue) {
                Id assignedDevId = wrapper.workItem.DeveloperLookup__c;

                if (assignedDevId == null || !developers.containsKey(assignedDevId)) {
                    assignedDevId = findNextAvailableDeveloper(devNextAvailableDate);
                }

                if (assignedDevId == null) {
                    continue;
                }

                Date devAvailableDate = devNextAvailableDate.get(assignedDevId);
                Date startDate = (Date.today() > devAvailableDate) ? Date.today() : devAvailableDate;
                wrapper.workItem.EstimatedStartDevDate__c = startDate;

                // Prefer DeveloperDaysSizeNumber__c when set; otherwise convert
                // EstimatedHoursNumber__c to days at 8h/day, rounded up so a 3h
                // task still consumes a full day. The else branch is unreachable
                // given loadWorkItems()'s filter, but kept as a safety net.
                Decimal effort;
                if (wrapper.workItem.DeveloperDaysSizeNumber__c != null && wrapper.workItem.DeveloperDaysSizeNumber__c > 0) {
                    effort = wrapper.workItem.DeveloperDaysSizeNumber__c;
                } else if (wrapper.workItem.EstimatedHoursNumber__c != null && wrapper.workItem.EstimatedHoursNumber__c > 0) {
                    effort = Math.ceil(wrapper.workItem.EstimatedHoursNumber__c / 8.0);
                } else {
                    effort = 1;
                }
                Date completionDate = addBusinessDays(startDate, Integer.valueOf(effort));
                wrapper.workItem.EstimatedEndDevDate__c = completionDate;

                Date nextAvailable = addBusinessDays(completionDate, 1);
                devNextAvailableDate.put(assignedDevId, nextAvailable);

                wrapper.workItem.ProjectedUATReadyDate__c = addBusinessDays(completionDate, this.uatBufferDays);

                workItemsToUpdate.add(wrapper.workItem);
                this.processedWorkItemIds.add(wrapper.workItem.Id);
            }

            // Pre-loop cleanup: items entirely outside loadWorkItems()'s filter
            // (no devdays AND no hours) never enter the simulation, so the loop
            // below never touches them. Without this, stale Estimated dates from
            // pre-PR #588 runs would persist forever on unsized items.
            for (WorkItem__c stale : queryUnsizedStaleItems()) {
                workItemsToUpdate.add(new WorkItem__c(
                    Id = stale.Id,
                    EstimatedStartDevDate__c = null,
                    EstimatedEndDevDate__c = null,
                    ProjectedUATReadyDate__c = null
                ));
            }

            for (WorkItem__c workItem : allWorkItems) {
                if (!this.processedWorkItemIds.contains(workItem.Id)) {
                    workItemsToUpdate.add(new WorkItem__c(
                        Id = workItem.Id,
                        EstimatedStartDevDate__c = null,
                        EstimatedEndDevDate__c = null,
                        ProjectedUATReadyDate__c = null
                    ));
                }
            }

            if (!workItemsToUpdate.isEmpty()) {
                Database.SaveResult[] results = Database.update(workItemsToUpdate, false);
                for (Database.SaveResult sr : results) {
                    if (!sr.isSuccess()) {
                        System.debug(LoggingLevel.ERROR, 'DeliveryWorkItemETAService update failed: ' + sr.getErrors());
                    }
                }
            }
        }

        // --- Helper Methods for the Calculator ---

        /**
         * @description Loads stage configuration from CMT for the calculator's workflow type.
         * Uses DeliveryWorkflowConfigService.getStagePhaseMap to dynamically resolve
         * which phases map to pre-dev vs active-dev stages, instead of hardcoding phase names.
         * Stages in the 'Planning' phase are treated as pre-development; stages in the
         * 'Development' phase are treated as active development. All other phases are ignored.
         */
        private void loadStageConfiguration() {
            this.preDevStages = new Set<String>();
            this.activeDevStages = new Set<String>();
            this.priorityWeights = DEFAULT_PRIORITY_WEIGHTS;
            this.uatBufferDays = DEFAULT_UAT_BUFFER_DAYS;

            Map<String, String> stageToPhase = DeliveryWorkflowConfigService.getStagePhaseMap(this.workflowType);
            for (String apiValue : stageToPhase.keySet()) {
                String phase = stageToPhase.get(apiValue);
                String apiVal = apiValue.toLowerCase().trim();
                if (phase == 'Planning') {
                    this.preDevStages.add(apiVal);
                } else if (phase == 'Development') {
                    this.activeDevStages.add(apiVal);
                }
            }
        }

        private Map<Id, User> loadResources() {
            List<User> developers = [
                SELECT Id, Name FROM User WHERE IsActive = TRUE
                WITH SYSTEM_MODE
                LIMIT 2000
            ];
            return new Map<Id, User>(developers);
        }

        private List<WorkItem__c> loadWorkItems() {
            // Items participate in ETA simulation if they have ANY effort sizing —
            // either DeveloperDaysSizeNumber__c (the engine's native unit) OR
            // EstimatedHoursNumber__c (which some orgs use exclusively).
            //
            // History: PR #588 originally restricted this to DeveloperDaysSizeNumber__c
            // > 0 to prevent the engine writing misleading "start = end = TODAY" values
            // for unsized items. That was correct in spirit but excluded 100% of
            // hour-sized portfolios — the engine processed zero items in those orgs
            // and stale dates persisted forever. Items missing BOTH fields are still
            // excluded (and have their stale dates cleaned by the pre-loop cleanup
            // pass in execute()).
            return [
                SELECT Id, Name, StageNamePk__c, PriorityPk__c,
                       DeveloperDaysSizeNumber__c, EstimatedHoursNumber__c,
                       SortOrderNumber__c, DeveloperLookup__c, CreatedDate
                FROM WorkItem__c
                WHERE StageNamePk__c NOT IN :DeliveryWorkItemETAService.effortTerminalStages
                  AND (
                      (DeveloperDaysSizeNumber__c != null AND DeveloperDaysSizeNumber__c > 0)
                      OR (EstimatedHoursNumber__c != null AND EstimatedHoursNumber__c > 0)
                  )
                WITH SYSTEM_MODE
                LIMIT 10000
            ];
        }

        /**
         * @description Finds active WorkItems that are unsized (no devdays AND no hours)
         *              but still carry stale Estimated date values from previous engine runs.
         *              These need to be nulled out so the UI doesn't render misleading bars.
         * @return List of WorkItem__c records carrying stale dates that should be cleared.
         */
        private List<WorkItem__c> queryUnsizedStaleItems() {
            return [
                SELECT Id
                FROM WorkItem__c
                WHERE StageNamePk__c NOT IN :DeliveryWorkItemETAService.effortTerminalStages
                  AND (DeveloperDaysSizeNumber__c = null OR DeveloperDaysSizeNumber__c <= 0)
                  AND (EstimatedHoursNumber__c = null OR EstimatedHoursNumber__c <= 0)
                  AND (
                      EstimatedStartDevDate__c != null
                      OR EstimatedEndDevDate__c != null
                      OR ProjectedUATReadyDate__c != null
                  )
                WITH SYSTEM_MODE
                LIMIT 10000
            ];
        }

        @SuppressWarnings('PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
        private List<WorkItemWrapper> buildAndSortQueue(List<WorkItem__c> allWorkItems, Set<Id> developerIds) {
            Set<Id> incompleteWorkItemIds = new Set<Id>();
            for (WorkItem__c t : allWorkItems) {
                if (t.StageNamePk__c != 'Done' && t.StageNamePk__c != 'Deployed to Prod') {
                    incompleteWorkItemIds.add(t.Id);
                }
            }

            Set<Id> allBlockedWorkItemIds = new Set<Id>();
            for (WorkItemDependency__c dep : [SELECT BlockedWorkItemLookup__c FROM WorkItemDependency__c WHERE BlockingWorkItemLookup__c IN :incompleteWorkItemIds AND TypePk__c IN ('Blocks', NULL) WITH SYSTEM_MODE]) {
                allBlockedWorkItemIds.add(dep.BlockedWorkItemLookup__c);
            }

            List<WorkItemWrapper> queue = new List<WorkItemWrapper>();

            for (WorkItem__c t : allWorkItems) {
                if (allBlockedWorkItemIds.contains(t.Id)) {
                    continue;
                }
                String stage = t.StageNamePk__c == null ? '' : t.StageNamePk__c.toLowerCase().trim();

                if (this.preDevStages.contains(stage) || this.activeDevStages.contains(stage)) {
                    queue.add(new WorkItemWrapper(t, this.activeDevStages, this.priorityWeights, this.prioritizedWorkItemIds));
                }
            }

            queue.sort();
            return queue;
        }

        private Id findNextAvailableDeveloper(Map<Id, Date> devSchedules) {
            Id nextDev = null;
            Date earliestDate = null;

            if (devSchedules.isEmpty()) {
                return null;
            }

            for (Id devId : devSchedules.keySet()) {
                Date thisDate = devSchedules.get(devId);
                if (earliestDate == null || thisDate < earliestDate) {
                    earliestDate = thisDate;
                    nextDev = devId;
                }
            }
            return nextDev;
        }

        @TestVisible
        private Date addBusinessDays(Date inputDate, Integer daysToAdd) {
            Date resultDate = inputDate;
            if (inputDate == null || daysToAdd == null || daysToAdd <= 0) { return inputDate; }

            Integer daysAdded = 0;
            while (daysAdded < daysToAdd) {
                resultDate = resultDate.addDays(1);
                Datetime tempDt = Datetime.newInstance(resultDate, Time.newInstance(0, 0, 0, 0));
                if (Integer.valueOf(tempDt.format('u')) < 6) {
                    daysAdded++;
                }
            }
            return resultDate;
        }
    }


    // #################################################################################
    // SECTION 4: Work Item Wrapper for Sorting
    // #################################################################################

    /**
     * @description Wrapper class for WorkItem__c to implement complex, multi-level sorting.
     */
    @SuppressWarnings('PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
    private class WorkItemWrapper implements Comparable {
        /** @description The WorkItem__c record being wrapped for sort comparison. */
        public WorkItem__c workItem { get; private set; }
        private final Integer stageCategory;     // 1 for ACTIVE_DEV, 2 for PRE_DEV
        private final Decimal priorityWeight;    // Lower is better (e.g., High=1, Med=2)
        private final Boolean isPrioritizedByLWC; // Absolute highest priority

        /**
         * @description Constructs a WorkItemWrapper that pre-computes sort keys for multi-level ordering.
         * @param t The WorkItem__c record to wrap
         * @param activeDevStages Set of stage API values considered active development
         * @param priorityWeights Map of priority picklist values to numeric sort weights
         * @param prioritizedIds Set of work item IDs explicitly prioritized by the LWC user
         */
        @SuppressWarnings('PMD.ExcessiveParameterList')
        public WorkItemWrapper(WorkItem__c t, Set<String> activeDevStages, Map<String, Decimal> priorityWeights, Set<Id> prioritizedIds) {
            this.workItem = t;
            this.isPrioritizedByLWC = prioritizedIds.contains(t.Id);

            String stage = t.StageNamePk__c == null ? '' : t.StageNamePk__c.toLowerCase().trim();
            this.stageCategory = activeDevStages.contains(stage) ? 1 : 2;

            this.priorityWeight = priorityWeights.get(t.PriorityPk__c);
            if (this.priorityWeight == null) { this.priorityWeight = 999; }
        }

        /**
         * @description Compares two WorkItemWrappers using multi-level sort: LWC priority,
         * stage category, priority weight, manual sort order, then creation date.
         * @param compareTo The other WorkItemWrapper object to compare against
         * @return Integer negative if this sorts first, positive if other sorts first, 0 if equal
         */
        public Integer compareTo(Object compareTo) {
            WorkItemWrapper other = (WorkItemWrapper)compareTo;

            // Rule 0: A work item explicitly prioritized by the LWC always comes first.
            if (this.isPrioritizedByLWC && !other.isPrioritizedByLWC) { return -1; }
            if (!this.isPrioritizedByLWC && other.isPrioritizedByLWC) { return 1; }

            // Rule 1: Stage Category (Active work items before pre-dev work items)
            if (this.stageCategory < other.stageCategory) { return -1; }
            if (this.stageCategory > other.stageCategory) { return 1; }

            // Rule 2: Priority Weight (Lower number is higher priority)
            if (this.priorityWeight < other.priorityWeight) { return -1; }
            if (this.priorityWeight > other.priorityWeight) { return 1; }

            // Rule 3: Manual Sort Order (Lower number is higher priority)
            Decimal thisSort = this.workItem.SortOrderNumber__c == null ? 9999 : this.workItem.SortOrderNumber__c;
            Decimal otherSort = other.workItem.SortOrderNumber__c == null ? 9999 : other.workItem.SortOrderNumber__c;
            if (thisSort < otherSort) { return -1; }
            if (thisSort > otherSort) { return 1; }

            // Rule 4: Creation Date (Older work items first)
            if (this.workItem.CreatedDate < other.workItem.CreatedDate) { return -1; }
            if (this.workItem.CreatedDate > other.workItem.CreatedDate) { return 1; }

            return 0; // Work items are considered equal
        }
    }
}
