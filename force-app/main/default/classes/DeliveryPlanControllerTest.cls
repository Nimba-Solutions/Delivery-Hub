/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryPlanController: dates follow the order and the
 *               weekends, a bad plan is refused in plain words and saves nothing,
 *               and a good one lands as a project with linked steps.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryPlanControllerTest {

    /** A Friday. */
    private static final Date FRIDAY = Date.newInstance(2027, 1, 8);

    private static DeliveryPlanController.Step step(String title, Decimal hours, List<Integer> waitsOn) {
        DeliveryPlanController.Step s = new DeliveryPlanController.Step();
        s.title = title;
        s.hours = hours;
        s.waitsOn = waitsOn;
        return s;
    }

    private static DeliveryPlanController.Options options(Boolean sideBySide) {
        DeliveryPlanController.Options o = new DeliveryPlanController.Options();
        o.startDate = FRIDAY;
        o.hoursPerDay = 6;
        o.sideBySide = sideBySide;
        return o;
    }

    private static List<DeliveryPlanController.Step> threeSteps() {
        return new List<DeliveryPlanController.Step>{
            step('Design', 6, null), step('Write the words', 7, new List<Integer>()), step('Build', null, new List<Integer>{ 1 })
        };
    }

    private static String refused(List<DeliveryPlanController.Step> steps, DeliveryPlanController.Options o) {
        try {
            DeliveryPlanController.createPlan('Project', null, steps, null, o);
            return null;
        } catch (AuraHandledException e) {
            return 'refused';
        }
    }

    @IsTest
    static void testOneAtATimeSkipsWeekends() {
        Test.startTest();
        DeliveryPlanController.Plan p = DeliveryPlanController.preview(threeSteps(), null, options(false));
        Test.stopTest();
        System.assertEquals(FRIDAY, p.steps[0].endDate, '6 hours is one day');
        System.assertEquals(FRIDAY.addDays(3), p.steps[1].startDate, 'next working day is Monday');
        System.assertEquals(FRIDAY.addDays(4), p.steps[1].endDate, '7 hours at 6 a day is two days');
        System.assertEquals(FRIDAY.addDays(5), p.steps[2].startDate, 'after the one before it');
        System.assertEquals(p.steps[2].endDate, p.endDate, 'the plan ends with its last step');
        System.assertEquals(13, p.totalHours, 'hours added up');
        System.assertEquals(1, p.withoutHours, 'and the gap is counted');
        System.assertEquals(0, [SELECT COUNT() FROM WorkItem__c], 'a preview saves nothing');
    }

    @IsTest
    static void testSideBySideFollowsOnlyTheLinks() {
        DeliveryPlanController.Options o = options(true);
        o.startDate = FRIDAY.addDays(1);
        Test.startTest();
        DeliveryPlanController.Plan p = DeliveryPlanController.preview(threeSteps(), null, o);
        Test.stopTest();
        System.assertEquals(FRIDAY.addDays(3), p.startDate, 'a Saturday start moves to Monday');
        System.assertEquals(p.startDate, p.steps[1].startDate, 'nothing to wait on, so it starts at once');
        System.assertEquals(p.startDate.addDays(1), p.steps[2].startDate, 'waits for the design only');
    }

    @IsTest
    static void testStepsMayWaitOnLaterOnes() {
        Test.startTest();
        DeliveryPlanController.Plan p = DeliveryPlanController.preview(new List<DeliveryPlanController.Step>{
            step('Build', 6, new List<Integer>{ 2 }), step('Design', 6, null) }, null, options(false));
        Test.stopTest();
        System.assert(p.steps[1].endDate < p.steps[0].startDate, 'design comes first although it is listed second');
    }

    @IsTest
    static void testBadPlansAreRefused() {
        DeliveryPlanController.Options none = options(false);
        none.startDate = null;
        DeliveryPlanController.Options zero = options(false);
        zero.hoursPerDay = 0;
        List<DeliveryPlanController.Step> many = new List<DeliveryPlanController.Step>();
        for (Integer i = 0; i < 101; i++) {
            many.add(step('Step', 1, null));
        }
        Test.startTest();
        System.assertNotEquals(null, refused(null, options(false)), 'no steps');
        System.assertNotEquals(null, refused(many, options(false)), 'too many');
        System.assertNotEquals(null, refused(threeSteps(), none), 'no start');
        System.assertNotEquals(null, refused(threeSteps(), zero), 'no hours a day');
        for (DeliveryPlanController.Step bad : new List<DeliveryPlanController.Step>{
            step(' ', 1, null), step('x'.repeat(101), 1, null), step('A', -1, null),
            step('A', 1, new List<Integer>{ 1 }), step('A', 1, new List<Integer>{ 7 })
        }) {
            System.assertNotEquals(null, refused(new List<DeliveryPlanController.Step>{ bad }, options(false)), 'refused: ' + bad);
        }
        System.assertNotEquals(null, refused(new List<DeliveryPlanController.Step>{
            step('A', 1, new List<Integer>{ 2 }), step('B', 1, new List<Integer>{ 1 }) }, options(false)), 'a circle');
        Boolean unnamed = false;
        try {
            DeliveryPlanController.createPlan(' ', null, threeSteps(), null, options(false));
        } catch (AuraHandledException e) {
            unnamed = true;
        }
        Test.stopTest();
        System.assert(unnamed, 'a project needs a name');
        System.assertEquals(0, [SELECT COUNT() FROM WorkItem__c], 'nothing was created');
    }

    @IsTest
    static void testCreatesTheProjectOnTheTimeline() {
        NetworkEntity__c client = new NetworkEntity__c(Name = 'Client', EntityTypePk__c = 'Client', StatusPk__c = 'Active');
        insert client;
        Test.startTest();
        Id projectId = DeliveryPlanController.createPlan('New shop', client.Id, threeSteps(), null, options(false));
        Test.stopTest();
        System.assertEquals(client.Id, DeliveryPlanController.getClients()[0].value, 'client offered');
        WorkItem__c project = [
            SELECT EstimatedHoursNumber__c, EstimatedStartDevDate__c, EstimatedEndDevDate__c, ActivatedDateTime__c
            FROM WorkItem__c WHERE Id = :projectId];
        System.assertEquals(null, project.EstimatedHoursNumber__c, 'hours live on the steps');
        System.assertNotEquals(null, project.ActivatedDateTime__c, 'shows on the timeline');
        List<WorkItem__c> steps = [
            SELECT BriefDescriptionTxt__c, EstimatedHoursNumber__c, EstimatedStartDevDate__c, EstimatedEndDevDate__c,
                   ClientNetworkEntityLookup__c
            FROM WorkItem__c WHERE ParentWorkItemLookup__c = :projectId ORDER BY SortOrderNumber__c];
        System.assertEquals(3, steps.size(), 'every step made');
        System.assertEquals(client.Id, steps[2].ClientNetworkEntityLookup__c, 'for the client');
        System.assertEquals(project.EstimatedStartDevDate__c, steps[0].EstimatedStartDevDate__c, 'project starts with its first step');
        System.assertEquals(project.EstimatedEndDevDate__c, steps[2].EstimatedEndDevDate__c, 'and ends with its last');
        WorkItemDependency__c link = [
            SELECT BlockingWorkItemLookup__c, BlockedWorkItemLookup__c, TypePk__c FROM WorkItemDependency__c];
        System.assertEquals(steps[0].Id, link.BlockingWorkItemLookup__c, 'design blocks');
        System.assertEquals(steps[2].Id, link.BlockedWorkItemLookup__c, 'build');
    }

    @IsTest
    static void testMakesAPlanFromDrafts() {
        insert new List<DraftItem__c>{
            new DraftItem__c(BriefDescriptionTxt__c = 'Second', BatchKeyTxt__c = 'b', SortOrderNumber__c = 4, WaitsOnTxt__c = '2, 3, x',
                DetailsTxt__c = 'A & B', SourceQuoteTxt__c = 'private remark'),
            new DraftItem__c(BriefDescriptionTxt__c = 'First', BatchKeyTxt__c = 'b', SortOrderNumber__c = 2, EstimatedHoursNumber__c = 3),
            new DraftItem__c(BriefDescriptionTxt__c = 'Dropped', BatchKeyTxt__c = 'b', SortOrderNumber__c = 3,
                RejectedDateTime__c = Datetime.now(), RejectReasonTxt__c = 'no')
        };
        Test.startTest();
        System.assertEquals('First', DeliveryPlanController.preview(null, 'b', options(false)).steps[0].title, 'in order');
        Id projectId = DeliveryPlanController.createPlan('From a call', null, null, 'b', options(false));
        Boolean again = false;
        try {
            DeliveryPlanController.createPlan('Twice', null, null, 'b', options(false));
        } catch (AuraHandledException e) {
            again = true;
        }
        Test.stopTest();
        System.assert(again, 'the drafts are used up');
        List<WorkItem__c> steps = [
            SELECT BriefDescriptionTxt__c, DetailsTxt__c FROM WorkItem__c
            WHERE ParentWorkItemLookup__c = :projectId ORDER BY SortOrderNumber__c];
        System.assertEquals(2, steps.size(), 'the rejected one stays out');
        System.assert(!steps[1].DetailsTxt__c.contains('private'), 'private words stay on the draft');
        System.assertEquals(1, [SELECT COUNT() FROM WorkItemDependency__c], 'one real link');
        System.assertEquals(2, [SELECT COUNT() FROM DraftItem__c WHERE WorkItemLookup__c != NULL AND AcceptedDateTime__c != NULL], 'accepted');
    }
}
