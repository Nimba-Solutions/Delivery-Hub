/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryGanttEditService through commitGanttPatches, the
 *               call the timeline makes: saved is saved, refused says why.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryGanttEditServiceTest {

    private static final Date START = Date.today().addDays(10);

    @TestSetup
    static void makeData() {
        List<WorkItem__c> items = new List<WorkItem__c>();
        for (String title : new List<String>{ 'Parent', 'Child', 'Blocker', 'Blocked', 'Plain' }) {
            items.add(new WorkItem__c(BriefDescriptionTxt__c = title, StageNamePk__c = 'Ready for Development', PriorityPk__c = 'Medium',
                ActivatedDateTime__c = Datetime.now(), EstimatedHoursNumber__c = 8,
                EstimatedStartDevDate__c = START, EstimatedEndDevDate__c = START.addDays(5)));
        }
        insert items;
        update new WorkItem__c(Id = items[1].Id, ParentWorkItemLookup__c = items[0].Id);
        insert new WorkItemDependency__c(BlockingWorkItemLookup__c = items[2].Id, BlockedWorkItemLookup__c = items[3].Id);
    }

    private static WorkItem__c item(String title) {
        return [SELECT Id, StageNamePk__c, PriorityPk__c, EstimatedHoursNumber__c, EstimatedStartDevDate__c, EstimatedEndDevDate__c, CalculatedETADate__c
            FROM WorkItem__c WHERE BriefDescriptionTxt__c = :title];
    }

    private static Map<String, Object> edit(String taskId, Map<String, Object> changes) {
        return new Map<String, Object>{ 'taskId' => taskId, 'kind' => 'edit', 'changes' => changes };
    }

    private static List<Object> commitRows(List<Object> patches) {
        return (List<Object>) DeliveryGanttController.commitGanttPatches(JSON.serialize(patches), 'a note').get('results');
    }

    private static String refusal(String title, Map<String, Object> changes) {
        Map<String, Object> row = (Map<String, Object>) commitRows(new List<Object>{ edit(item(title).Id, changes) })[0];
        System.assertEquals(row.get('error') == null, row.get('ok'), 'ok and error agree');
        return (String) row.get('error');
    }

    /** @description Every field the detail panel offers is really saved. */
    @IsTest
    static void testSavesEveryField() {
        Id plainId = item('Plain').Id;
        Test.startTest();
        Map<String, Object> result = DeliveryGanttController.commitGanttPatches(JSON.serialize(new List<Object>{ edit(plainId, new Map<String, Object>{
            'Title' => 'Renamed', 'stage' => 'In Development', 'priority' => 'High', 'estimatedHours' => 12.5,
            'startDate' => String.valueOf(START.addDays(1)), 'endDate' => String.valueOf(START.addDays(9))
        }) }), null);
        Test.stopTest();
        System.assertEquals(true, result.get('ok'), String.valueOf(result));
        WorkItem__c saved = item('Renamed');
        System.assertEquals('In Development', saved.StageNamePk__c, 'stage');
        System.assertEquals('High', saved.PriorityPk__c, 'priority');
        System.assertEquals(12.5, saved.EstimatedHoursNumber__c, 'hours');
        System.assertEquals(START.addDays(1), saved.EstimatedStartDevDate__c, 'start');
        System.assertEquals(START.addDays(9), saved.EstimatedEndDevDate__c, 'end');
        System.assertEquals(START.addDays(9), saved.CalculatedETADate__c, 'the committed end is the ETA');
    }

    /** @description A refused row doesn't undo the others, and says why. */
    @IsTest
    static void testRowsStandAlone() {
        Id blockedId = item('Blocked').Id;
        Id plainId = item('Plain').Id;
        Test.startTest();
        List<Object> rows = commitRows(new List<Object>{
            edit(blockedId, new Map<String, Object>{ 'stage' => 'In Development', 'estimatedHours' => 99 }),
            edit(plainId, new Map<String, Object>{ 'estimatedHours' => 3 }),
            new Map<String, Object>{ 'taskId' => plainId, 'kind' => 'reorder', 'reorderPayload' => new Map<String, Object>{ 'priorityGroup' => 'deferred' } },
            new Map<String, Object>{ 'taskId' => plainId, 'kind' => 'reorder', 'reorderPayload' => new Map<String, Object>{ 'parentId' => 'nonsense' } },
            edit('nonsense', new Map<String, Object>{ 'estimatedHours' => 3 }),
            new Map<String, Object>{ 'taskId' => plainId, 'kind' => 'other' }
        });
        Test.stopTest();
        List<Boolean> saved = new List<Boolean>();
        for (Object row : rows) {
            saved.add((Boolean) ((Map<String, Object>) row).get('ok'));
        }
        System.assertEquals(new List<Boolean>{ false, true, true, false, false, false }, saved, String.valueOf(rows));
        System.assert(String.valueOf(((Map<String, Object>) rows[0]).get('error')).contains('blocked by: Blocker'), 'the blocker is named');
        System.assertEquals(8, item('Blocked').EstimatedHoursNumber__c, 'nothing of a refused row is saved');
        System.assertEquals(3, item('Plain').EstimatedHoursNumber__c, 'the good row is');
        System.assertEquals(1, [SELECT COUNT() FROM WorkItem__c WHERE PriorityGroupPk__c = 'deferred'], 'and the good move');
    }

    /** @description Stage changes follow the workflow's allowed moves. */
    @IsTest
    static void testStageRules() {
        Test.startTest();
        System.assert(refusal('Plain', new Map<String, Object>{ 'stage' => 'Done' }).contains('from Ready for Development to Done'), 'no jumping');
        System.assertEquals('Ready for Development', item('Plain').StageNamePk__c, 'unchanged');
        System.assertEquals(null, refusal('Plain', new Map<String, Object>{ 'stage' => 'In Development' }), 'an allowed move');
        System.assert(refusal('Plain', new Map<String, Object>{ 'stage' => 'Ready for Scratch Test' }).startsWith('Fill in '), 'required field first');
        Test.stopTest();
    }

    /** @description What can't be saved is refused, never dropped in silence. */
    @IsTest
    static void testRefusals() {
        Test.startTest();
        System.assert(refusal('Plain', new Map<String, Object>{ 'Title' => ' ' }).endsWith('can\'t be blank.'), 'blank title');
        System.assert(refusal('Plain', new Map<String, Object>{ 'endDate' => null }).endsWith('can\'t be blank.'), 'cleared date');
        System.assert(refusal('Plain', new Map<String, Object>{ 'endDate' => String.valueOf(START.addDays(-1)) }).contains('before the start'), 'backwards');
        System.assert(refusal('Plain', new Map<String, Object>{ 'estimatedHours' => -1 }).contains('less than zero'), 'negative hours');
        System.assert(refusal('Plain', new Map<String, Object>{ 'ownerId' => 'x' }).contains('can\'t be changed here'), 'a field it does not offer');
        System.assert(refusal('Parent', new Map<String, Object>{ 'startDate' => String.valueOf(START) }).contains('items under it'), 'parent dates');
        System.assert(refusal('Parent', new Map<String, Object>{ 'estimatedHours' => 1 }).contains('items under it'), 'parent hours');
        System.assertEquals(null, refusal('Parent', new Map<String, Object>{ 'priority' => 'Low' }), 'a parent\'s own fields still save');
        Test.stopTest();
    }

    /** @description Twenty five moves take one update, not one each. */
    @IsTest
    static void testManyRowsOneUpdate() {
        List<WorkItem__c> items = new List<WorkItem__c>();
        for (Integer i = 0; i < 25; i++) {
            items.add(new WorkItem__c(BriefDescriptionTxt__c = 'Bulk ' + i, StageNamePk__c = 'Backlog', ActivatedDateTime__c = Datetime.now()));
        }
        insert items;
        List<Object> patches = new List<Object>();
        for (WorkItem__c wi : items) {
            patches.add(edit(wi.Id, new Map<String, Object>{ 'startDate' => String.valueOf(START), 'endDate' => String.valueOf(START.addDays(2)) }));
        }
        Test.startTest();
        Map<String, Object> result = DeliveryGanttController.commitGanttPatches(JSON.serialize(patches), null);
        System.assert(Limits.getDmlStatements() < 25, 'one update for all, plus what the trigger does');
        Test.stopTest();
        System.assertEquals(25, result.get('committed'), 'all saved');
    }
}
