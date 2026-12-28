/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Tests for DeliveryWorkItemDependenciesController.
 * @author Cloud Nimbus LLC
 */
@IsTest
private class DeliveryWorkItemDepsControllerTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    @TestSetup
    static void setup() {
        WorkItem__c blocker = new WorkItem__c(BriefDescriptionTxt__c = 'Blocker', StageNamePk__c = 'In Development');
        WorkItem__c blocked = new WorkItem__c(BriefDescriptionTxt__c = 'Blocked', StageNamePk__c = 'Ready for Development');
        insert new List<WorkItem__c>{ blocker, blocked };

        insert new WorkItemDependency__c(
            BlockingWorkItemLookup__c = blocker.Id,
            BlockedWorkItemLookup__c  = blocked.Id,
            TypePk__c          = 'Blocks'
        );
    }

    @IsTest
    static void testGetDependenciesBlocking() {
        System.runAs(testUser) {
            WorkItem__c blocker = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Blocker' LIMIT 1];
            Map<String, Object> result = DeliveryWorkItemDependenciesController.getDependencies(blocker.Id);
            List<Object> blocking = (List<Object>) result.get('blocking');
            System.assertEquals(1, blocking.size(), 'Should find 1 work item being blocked');
        }
    }

    @IsTest
    static void testGetDependenciesBlockedBy() {
        System.runAs(testUser) {
            WorkItem__c blocked = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Blocked' LIMIT 1];
            Map<String, Object> result = DeliveryWorkItemDependenciesController.getDependencies(blocked.Id);
            List<Object> blockedBy = (List<Object>) result.get('blockedBy');
            System.assertEquals(1, blockedBy.size(), 'Should find 1 blocker');
        }
    }

    @IsTest
    static void testGetDependenciesNone() {
        System.runAs(testUser) {
            WorkItem__c lone = new WorkItem__c(BriefDescriptionTxt__c = 'Solo', StageNamePk__c = 'Backlog');
            insert lone;
            Map<String, Object> result = DeliveryWorkItemDependenciesController.getDependencies(lone.Id);
            List<Object> blocking  = (List<Object>) result.get('blocking');
            List<Object> blockedBy = (List<Object>) result.get('blockedBy');
            System.assertEquals(0, blocking.size());
            System.assertEquals(0, blockedBy.size());
        }
    }

    /**
     * @description A finished blocker is marked finished, by the same rule that
     *              lets the item start; the item itself counts as not started.
     */
    @IsTest
    static void testFinishedFollowsTheBlocker() {
        System.runAs(testUser) {
            WorkItem__c blocker = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Blocker' LIMIT 1];
            WorkItem__c blocked = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Blocked' LIMIT 1];

            Map<String, Object> before = DeliveryWorkItemDependenciesController.getDependencies(blocked.Id);
            System.assertEquals(false, rows(before, 'blockedBy')[0].finished, 'still in development');
            System.assertEquals(true, before.get('notStarted'), 'waiting item has not begun');

            Test.startTest();
            update new WorkItem__c(Id = blocker.Id, StageNamePk__c = 'Deployed to Prod');
            Map<String, Object> after = DeliveryWorkItemDependenciesController.getDependencies(blocked.Id);
            update new WorkItem__c(Id = blocked.Id, StageNamePk__c = 'In Development');
            Test.stopTest();

            System.assertEquals(true, rows(after, 'blockedBy')[0].finished, 'shipped blocker is finished');
            Map<String, Object> begun = DeliveryWorkItemDependenciesController.getDependencies(blocked.Id);
            System.assertEquals(false, begun.get('notStarted'), 'item in development has begun');
        }
    }

    /**
     * @description A 'Relates To' link is information: it does not stop the
     *              item from starting. A 'Blocks' link does.
     */
    @IsTest
    static void testOnlyBlocksStopsAStart() {
        System.runAs(testUser) {
            WorkItem__c blocked = [SELECT Id FROM WorkItem__c WHERE BriefDescriptionTxt__c = 'Blocked' LIMIT 1];
            WorkItemDependency__c dep = [SELECT Id FROM WorkItemDependency__c LIMIT 1];
            Test.startTest();
            Database.SaveResult held = Database.update(
                new WorkItem__c(Id = blocked.Id, StageNamePk__c = 'In Development'), false);
            update new WorkItemDependency__c(Id = dep.Id, TypePk__c = 'Relates To');
            Database.SaveResult free = Database.update(
                new WorkItem__c(Id = blocked.Id, StageNamePk__c = 'In Development'), false);
            Test.stopTest();
            System.assert(!held.isSuccess(), 'a blocker still stops the start');
            System.assert(free.isSuccess(), 'a related item does not: ' + free.getErrors());
        }
    }

    /**
     * @description A blocker is never hidden behind a long list of links that
     *              are only for information.
     */
    @IsTest
    static void testBlockerSurvivesALongList() {
        System.runAs(testUser) {
            List<WorkItem__c> items = new List<WorkItem__c>();
            for (Integer i = 0; i < 23; i++) {
                items.add(new WorkItem__c(BriefDescriptionTxt__c = 'Many ' + i, StageNamePk__c = 'Ready for Development'));
            }
            insert items;
            List<WorkItemDependency__c> links = new List<WorkItemDependency__c>();
            for (Integer i = 1; i < 23; i++) {
                links.add(new WorkItemDependency__c(BlockedWorkItemLookup__c = items[0].Id,
                    BlockingWorkItemLookup__c = items[i].Id, TypePk__c = i == 22 ? 'Blocks' : 'Relates To'));
            }
            insert links;
            Test.startTest();
            List<DeliveryWorkItemDependenciesController.DependencyRow> found =
                rows(DeliveryWorkItemDependenciesController.getDependencies(items[0].Id), 'blockedBy');
            Test.stopTest();
            System.assertEquals(20, found.size(), 'the card still shows twenty');
            System.assertEquals('Many 22', found[0].title, 'the blocker comes first');
        }
    }

    private static List<DeliveryWorkItemDependenciesController.DependencyRow> rows(Map<String, Object> result, String key) {
        return (List<DeliveryWorkItemDependenciesController.DependencyRow>) result.get(key);
    }
}
