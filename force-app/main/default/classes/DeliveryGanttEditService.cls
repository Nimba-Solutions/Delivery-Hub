/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Saves what a person changed on timeline items (title, stage,
 *               priority, hours, dates). Good rows are saved even when others
 *               are refused; every refused row comes back with its reason.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity, PMD.CognitiveComplexity')
public with sharing class DeliveryGanttEditService {

    // What the timeline may change, by the key it sends (lower case).
    private static final Map<String, Schema.SObjectField> EDITABLE = new Map<String, Schema.SObjectField>{
        'title' => WorkItem__c.BriefDescriptionTxt__c,
        'stage' => WorkItem__c.StageNamePk__c,
        'priority' => WorkItem__c.PriorityPk__c,
        'estimatedhours' => WorkItem__c.EstimatedHoursNumber__c,
        'startdate' => WorkItem__c.EstimatedStartDevDate__c,
        'enddate' => WorkItem__c.EstimatedEndDevDate__c
    };

    // A row that can't be saved, with a message meant for the person.
    private class RefusedException extends Exception {}

    /**
     * @description Saves the edits, one update for all of them.
     * @param changesByItem Work item Id (text) to its changes: key to new value.
     * @return Work item Id (text) to the reason it was not saved. Saved items are absent.
     */
    public static Map<String, String> save(Map<String, Map<String, Object>> changesByItem) {
        Map<String, String> problems = new Map<String, String>();
        // Asked of the object, as the Board does. Asked field by field, the user who builds the package is refused.
        if (!Schema.sObjectType.WorkItem__c.isUpdateable()) {
            for (String key : changesByItem.keySet()) {
                problems.put(key, 'You don\'t have permission to change work items.');
            }
            return problems;
        }
        Map<Id, WorkItem__c> current = loadItems(changesByItem);
        Map<Id, Boolean> parents = loadParents(current.keySet());
        List<WorkItem__c> updates = new List<WorkItem__c>();
        List<String> keys = new List<String>();
        for (String key : changesByItem.keySet()) {
            try {
                WorkItem__c old = key instanceof Id ? current.get((Id) key) : null;
                if (old == null) {
                    throw new RefusedException('This item no longer exists, or you can\'t see it.');
                }
                updates.add(buildUpdate(old, changesByItem.get(key), parents));
                keys.add(key);
            } catch (Exception e) {
                problems.put(key, e.getMessage());
            }
        }
        List<Database.SaveResult> results = Database.update(updates, false); //NOPMD - object access checked above; only the fields in EDITABLE
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                List<String> reasons = new List<String>();
                for (Database.Error err : results[i].getErrors()) {
                    reasons.add(err.getMessage());
                }
                problems.put(keys[i], String.join(reasons, ' '));
            }
        }
        return problems;
    }

    private static WorkItem__c buildUpdate(WorkItem__c old, Map<String, Object> changes, Map<Id, Boolean> parents) {
        WorkItem__c item = new WorkItem__c(Id = old.Id);
        WorkItem__c after = old.clone(true, true);
        for (String key : changes.keySet()) {
            Schema.SObjectField field = EDITABLE.get(key.toLowerCase());
            if (field == null) {
                throw new RefusedException(key + ' can\'t be changed here.');
            }
            Object value = convert(field, changes.get(key));
            item.put(field, value);
            after.put(field, value);
        }
        checkRequired(item);
        checkParent(item, parents);
        if (after.EstimatedStartDevDate__c != null && after.EstimatedEndDevDate__c < after.EstimatedStartDevDate__c) {
            throw new RefusedException('The end date is before the start date.');
        }
        if (item.isSet(WorkItem__c.StageNamePk__c) && item.StageNamePk__c != old.StageNamePk__c) {
            checkStage(old, after);
        }
        if (item.EstimatedEndDevDate__c != null) {
            // The end someone committed is the date everyone else is shown.
            item.CalculatedETADate__c = item.EstimatedEndDevDate__c;
        }
        return item;
    }

    private static Object convert(Schema.SObjectField field, Object raw) {
        String text = raw == null ? '' : String.valueOf(raw).trim();
        if (text == '') {
            return null;
        }
        Schema.DisplayType kind = field.getDescribe().getType();
        if (kind == Schema.DisplayType.DATE) {
            return Date.valueOf(text);
        }
        if (kind == Schema.DisplayType.DOUBLE) {
            Decimal hours = Decimal.valueOf(text);
            if (hours < 0) {
                throw new RefusedException('Hours can\'t be less than zero.');
            }
            return hours;
        }
        return text;
    }

    // The timeline can't show an item without these, so blank is refused rather than ignored.
    private static void checkRequired(WorkItem__c item) {
        for (Schema.SObjectField field : new List<Schema.SObjectField>{
            WorkItem__c.BriefDescriptionTxt__c, WorkItem__c.StageNamePk__c,
            WorkItem__c.EstimatedStartDevDate__c, WorkItem__c.EstimatedEndDevDate__c
        }) {
            if (item.isSet(field) && item.get(field) == null) {
                throw new RefusedException(field.getDescribe().getLabel() + ' can\'t be blank.');
            }
        }
    }

    // A parent's bar and hours are added up from the items under it, so its own would never show.
    private static void checkParent(WorkItem__c item, Map<Id, Boolean> parents) {
        if (!parents.containsKey(item.Id)) {
            return;
        }
        if (item.isSet(WorkItem__c.EstimatedStartDevDate__c) || item.isSet(WorkItem__c.EstimatedEndDevDate__c)) {
            throw new RefusedException('Its dates come from the items under it. Move those instead.');
        }
        if (item.isSet(WorkItem__c.EstimatedHoursNumber__c) && parents.get(item.Id)) {
            throw new RefusedException('Its hours are added up from the items under it. Change those instead.');
        }
    }

    // The Board's rules: only allowed moves, and the target stage's required fields filled in.
    private static void checkStage(WorkItem__c old, WorkItem__c after) {
        Map<String, Object> config = DeliveryWorkflowConfigService.getWorkflowConfig(old.WorkflowTypeTxt__c);
        for (Object stage : (List<Object>) config.get('stages')) {
            Map<String, Object> info = (Map<String, Object>) stage;
            if (info.get('apiValue') != old.StageNamePk__c) {
                continue;
            }
            List<String> forward = (List<String>) info.get('forwardTransitions');
            Set<String> allowed = new Set<String>(forward);
            allowed.addAll((List<String>) info.get('backtrackTransitions'));
            if (!allowed.isEmpty() && !allowed.contains(after.StageNamePk__c)) {
                throw new RefusedException('It can\'t go from ' + old.StageNamePk__c + ' to ' + after.StageNamePk__c
                    + '. Next can be: ' + String.join(forward, ', ') + '.');
            }
        }
        for (String name : DeliveryWorkItemController.getRequiredFieldsForStage(after.StageNamePk__c)) {
            Schema.SObjectField field = fieldNamed(name);
            if (field != null && after.get(field) == null) {
                throw new RefusedException('Fill in ' + field.getDescribe().getLabel() + ' before moving it to '
                    + after.StageNamePk__c + '.');
            }
        }
    }

    private static Map<Id, WorkItem__c> loadItems(Map<String, Map<String, Object>> changesByItem) {
        Set<Id> itemIds = new Set<Id>();
        Set<String> names = new Set<String>{ 'Id' };
        for (Schema.SObjectField field : EDITABLE.values()) {
            names.add(field.getDescribe().getName());
        }
        names.add(WorkItem__c.WorkflowTypeTxt__c.getDescribe().getName());
        for (String key : changesByItem.keySet()) {
            if (key instanceof Id) {
                itemIds.add((Id) key);
            }
            Object stage = changesByItem.get(key).get('stage');
            if (stage != null) {
                for (String name : DeliveryWorkItemController.getRequiredFieldsForStage(String.valueOf(stage))) {
                    Schema.SObjectField required = fieldNamed(name);
                    if (required != null) {
                        names.add(required.getDescribe().getName());
                    }
                }
            }
        }
        return new Map<Id, WorkItem__c>((List<WorkItem__c>) Database.query( // NOPMD - names come from describe, never from the caller
            'SELECT ' + String.join(new List<String>(names), ', ') + ' FROM WorkItem__c WHERE Id IN :itemIds WITH SYSTEM_MODE'));
    }

    // Setup names fields without a prefix; in an installed package the describe map may need it.
    private static Schema.SObjectField fieldNamed(String name) {
        Schema.DescribeSObjectResult about = WorkItem__c.SObjectType.getDescribe();
        Map<String, Schema.SObjectField> all = about.fields.getMap();
        Schema.SObjectField plain = all.get(name);
        return plain != null ? plain : all.get(about.getName().removeEnd(about.getLocalName()) + name);
    }

    // Items with open items under them, and whether any of those has hours. Same scope as the timeline.
    private static Map<Id, Boolean> loadParents(Set<Id> itemIds) {
        Map<Id, Boolean> parents = new Map<Id, Boolean>();
        Set<String> finished = DeliveryWorkflowConfigService.getAllEffortTerminalStageValues();
        for (WorkItem__c child : [
            SELECT ParentWorkItemLookup__c, EstimatedHoursNumber__c
            FROM WorkItem__c
            WHERE ParentWorkItemLookup__c IN :itemIds AND ActivatedDateTime__c != null
              AND ArchivedDateTime__c = null AND TemplateMarkedDateTime__c = null AND StageNamePk__c NOT IN :finished
            WITH SYSTEM_MODE
        ]) {
            parents.put(child.ParentWorkItemLookup__c,
                child.EstimatedHoursNumber__c != null || parents.get(child.ParentWorkItemLookup__c) == true);
        }
        return parents;
    }
}
