/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Controller for the deliveryWorkItemDependencies LWC.
 *              Returns blocking and blocked-by work item relationships for a given work item.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.AvoidGlobalModifier')
global with sharing class DeliveryWorkItemDependenciesController {

    private static final Integer MAX_SHOWN = 20;
    private static final Integer MAX_SCANNED = 2000;

    /** @description Summary of a related work item shown in the dependency view. */
    global class DependencyRow {
        @AuraEnabled public String id;
        @AuraEnabled public String name;
        @AuraEnabled public String title;
        @AuraEnabled public String stage;
        @AuraEnabled public String type;
        /** @description True once the item no longer holds anything up (same rule as the start check in DeliveryWorkItemTriggerHandler). */
        @AuraEnabled public Boolean finished;
    }

    /**
     * @description Returns work items that this work item is blocking, and work items blocking this work item.
     * @param workItemId The WorkItem__c record Id.
     * @return Map with 'blocking' and 'blockedBy' lists of DependencyRow, and
     *         'notStarted' / 'isFinished': where the item itself stands.
     */
    @AuraEnabled(cacheable=true)
    global static Map<String, Object> getDependencies(Id workItemId) {
        Map<String, Object> result = new Map<String, Object>();
        result.put('blocking',   fetchBlocking(workItemId));
        result.put('blockedBy',  fetchBlockedBy(workItemId));
        String stage = stageOf(workItemId);
        result.put('isFinished', finishedStages.contains(stage));
        result.put('notStarted', isNotStarted(stage));
        return result;
    }

    // Links that hold work up are never cut off. The rest are for information
    // and only fill what is left of the first MAX_SHOWN.
    private static List<DependencyRow> blocksFirst(List<DependencyRow> rows) {
        List<DependencyRow> kept = new List<DependencyRow>();
        List<DependencyRow> others = new List<DependencyRow>();
        for (DependencyRow row : rows) {
            if (row.type == null || row.type == 'Blocks') {
                kept.add(row);
            } else {
                others.add(row);
            }
        }
        for (DependencyRow row : others) {
            if (kept.size() >= MAX_SHOWN) {
                break;
            }
            kept.add(row);
        }
        return kept;
    }

    private static Set<String> finishedStages {
        get {
            if (finishedStages == null) {
                finishedStages = DeliveryWorkflowConfigService.getAllEffortTerminalStageValues();
            }
            return finishedStages;
        }
        set;
    }

    private static String stageOf(Id workItemId) {
        List<WorkItem__c> found = [SELECT StageNamePk__c FROM WorkItem__c WHERE Id = :workItemId WITH SYSTEM_MODE];
        return found.isEmpty() ? null : found[0].StageNamePk__c;
    }

    private static Boolean isNotStarted(String stage) {
        return stage != null && !finishedStages.contains(stage)
            && (stage == 'Ready for Development'
                || !DeliveryWorkflowConfigService.getInFlightStageValues().contains(stage));
    }

    private static List<DependencyRow> fetchBlocking(Id workItemId) {
        List<DependencyRow> rows = new List<DependencyRow>();
        for (WorkItemDependency__c td : [
            SELECT BlockedWorkItemLookup__r.Id, BlockedWorkItemLookup__r.Name,
                   BlockedWorkItemLookup__r.BriefDescriptionTxt__c, BlockedWorkItemLookup__r.StageNamePk__c,
                   TypePk__c
            FROM WorkItemDependency__c
            WHERE BlockingWorkItemLookup__c = :workItemId
            WITH SYSTEM_MODE
            ORDER BY BlockedWorkItemLookup__r.Name ASC
            LIMIT :MAX_SCANNED
        ]) {
            DependencyRow row = new DependencyRow();
            row.id    = td.BlockedWorkItemLookup__r.Id;
            row.name  = td.BlockedWorkItemLookup__r.Name;
            row.title = td.BlockedWorkItemLookup__r.BriefDescriptionTxt__c;
            row.stage = td.BlockedWorkItemLookup__r.StageNamePk__c;
            row.type  = td.TypePk__c;
            row.finished = finishedStages.contains(row.stage);
            rows.add(row);
        }
        return blocksFirst(rows);
    }

    private static List<DependencyRow> fetchBlockedBy(Id workItemId) {
        List<DependencyRow> rows = new List<DependencyRow>();
        for (WorkItemDependency__c td : [
            SELECT BlockingWorkItemLookup__r.Id, BlockingWorkItemLookup__r.Name,
                   BlockingWorkItemLookup__r.BriefDescriptionTxt__c, BlockingWorkItemLookup__r.StageNamePk__c,
                   TypePk__c
            FROM WorkItemDependency__c
            WHERE BlockedWorkItemLookup__c = :workItemId
            WITH SYSTEM_MODE
            ORDER BY BlockingWorkItemLookup__r.Name ASC
            LIMIT :MAX_SCANNED
        ]) {
            DependencyRow row = new DependencyRow();
            row.id    = td.BlockingWorkItemLookup__r.Id;
            row.name  = td.BlockingWorkItemLookup__r.Name;
            row.title = td.BlockingWorkItemLookup__r.BriefDescriptionTxt__c;
            row.stage = td.BlockingWorkItemLookup__r.StageNamePk__c;
            row.type  = td.TypePk__c;
            row.finished = finishedStages.contains(row.stage);
            rows.add(row);
        }
        return blocksFirst(rows);
    }
}
