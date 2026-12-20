/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryVelocityService. Covers team velocity, developer velocity,
 *               projected completion, capacity utilization, and the combined dashboard.
 * @author Cloud Nimbus LLC
 */
@isTest
private class DeliveryVelocityServiceTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    @testSetup
    static void setup() {
        DeliveryTriggerControl.disableAfterLogic();

        List<WorkItem__c> items = new List<WorkItem__c>{
            // Active items (non-terminal)
            new WorkItem__c(BriefDescriptionTxt__c = 'Active 1', StageNamePk__c = 'In Development',
                            PriorityPk__c = 'High', SortOrderNumber__c = 1, ActivatedDateTime__c = Datetime.now(),
                            WorkflowTypeTxt__c = 'Software_Delivery'),
            new WorkItem__c(BriefDescriptionTxt__c = 'Active 2', StageNamePk__c = 'QA In Progress',
                            PriorityPk__c = 'Medium', SortOrderNumber__c = 2, ActivatedDateTime__c = Datetime.now(),
                            WorkflowTypeTxt__c = 'Software_Delivery'),
            new WorkItem__c(BriefDescriptionTxt__c = 'Active 3', StageNamePk__c = 'Backlog',
                            PriorityPk__c = 'Low', SortOrderNumber__c = 3, ActivatedDateTime__c = Datetime.now(),
                            WorkflowTypeTxt__c = 'Software_Delivery'),
            // Completed items
            new WorkItem__c(BriefDescriptionTxt__c = 'Done 1', StageNamePk__c = 'Done',
                            PriorityPk__c = 'Medium', SortOrderNumber__c = 4, ActivatedDateTime__c = Datetime.now(),
                            WorkflowTypeTxt__c = 'Software_Delivery'),
            new WorkItem__c(BriefDescriptionTxt__c = 'Done 2', StageNamePk__c = 'Done',
                            PriorityPk__c = 'Low', SortOrderNumber__c = 5, ActivatedDateTime__c = Datetime.now(),
                            WorkflowTypeTxt__c = 'Software_Delivery'),
            // Template (should be excluded)
            new WorkItem__c(BriefDescriptionTxt__c = 'Template 1', StageNamePk__c = 'Done',
                            PriorityPk__c = 'Low', SortOrderNumber__c = 6, ActivatedDateTime__c = Datetime.now(),
                            TemplateMarkedDateTime__c = Datetime.now(), WorkflowTypeTxt__c = 'Software_Delivery')
        };
        insert items;

        DeliveryTriggerControl.enableAfterLogic();
    }

    @isTest
    static void testGetTeamVelocityDefault() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.getTeamVelocity('Software_Delivery', null);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Result must not be null');
            System.assert(result.size() > 0, 'Should have at least one week bucket');

            for (DeliveryVelocityService.WeeklyVelocity wv : result) {
                System.assertNotEquals(null, wv.weekLabel, 'Week label must be set');
                System.assert(wv.completedCount >= 0, 'Completed count must be non-negative');
                System.assertNotEquals(null, wv.weekStart, 'Week start must be set');
            }
        }
    }

    @isTest
    static void testGetTeamVelocityCustomWeeks() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.getTeamVelocity('Software_Delivery', 4);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Result must not be null');
        }
    }

    @isTest
    static void testGetTeamVelocityBlankWorkflow() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.getTeamVelocity('', 8);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Blank workflow should default and return data');
        }
    }

    @isTest
    static void testGetTeamVelocityZeroWeeks() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.getTeamVelocity('Software_Delivery', 0);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Zero weeks should default to 8');
        }
    }

    @isTest
    static void testGetDeveloperVelocity() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.getDeveloperVelocity(UserInfo.getUserId(), 8);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Developer velocity must not be null');
        }
    }

    @isTest
    static void testGetDeveloperVelocityBlankId() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.getDeveloperVelocity('', 8);
            Test.stopTest();

            System.assertEquals(0, result.size(), 'Blank developer ID should return empty list');
        }
    }

    @isTest
    static void testGetDeveloperVelocityNullWeeks() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.getDeveloperVelocity(UserInfo.getUserId(), null);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Null weeks should default to 8');
        }
    }

    @isTest
    static void testGetProjectedCompletion() {
        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.ProjectionResult result =
                DeliveryVelocityService.getProjectedCompletion('Software_Delivery');
            Test.stopTest();

            System.assertNotEquals(null, result, 'Projection result must not be null');
            System.assert(result.remainingItems >= 0, 'Remaining items must be non-negative');
            System.assert(result.averageVelocity >= 0, 'Average velocity must be non-negative');
        }
    }

    @isTest
    static void testGetProjectedCompletionBlankWorkflow() {
        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.ProjectionResult result =
                DeliveryVelocityService.getProjectedCompletion('');
            Test.stopTest();

            System.assertNotEquals(null, result, 'Blank workflow should default and return data');
        }
    }

    /**
     * @description In-memory team-pool CMT row (rows can't be inserted via DML).
     * @param monthlyHours Monthly capacity hours for the row.
     * @return The unsaved DeveloperCapacity__mdt row.
     */
    private static DeveloperCapacity__mdt teamPoolRow(Decimal monthlyHours) {
        return new DeveloperCapacity__mdt(
            Label = 'Delivery Team',
            DeveloperName = 'Delivery_Team',
            MonthlyCapacityHoursNumber__c = monthlyHours,
            AllocationPercentNumber__c = 100,
            WorkflowTypeNameTxt__c = 'Software_Delivery'
        );
    }

    /**
     * @description Stamps an estimate on the three active setup items (trigger-safe).
     * @param hours Estimated hours to stamp on each active item.
     */
    private static void estimateActiveItems(Decimal hours) {
        List<WorkItem__c> actives = [
            SELECT Id FROM WorkItem__c
            WHERE StageNamePk__c != 'Done' AND TemplateMarkedDateTime__c = null
        ];
        for (WorkItem__c wi : actives) {
            wi.EstimatedHoursNumber__c = hours;
        }
        DeliveryTriggerControl.disableAfterLogic();
        update actives;
        DeliveryTriggerControl.enableAfterLogic();
    }

    // ────────────────────────────────────────────────────────────────────
    // W5.1 / F14 — capacity floor on the projection denominator (DECISION-G3).
    // ────────────────────────────────────────────────────────────────────

    @isTest
    static void testProjectionCapacityFloorKillsNearZeroDenominator() {
        // Setup data: 2 completed items this week over an 8-week window → avg
        // velocity 0.25 items/wk; 3 remaining. Pure history would project
        // ceil(3 / 0.25) = 12 weeks out (the "2028"-style explosion in miniature).
        // With a 1000 h/mo team capacity and 20h average estimates, the
        // capacity-implied throughput (230.77 / 20 ≈ 11.54 items/wk) floors the
        // denominator → the backlog lands in 1 week, reconciled with the Forecast tab.
        estimateActiveItems(20);
        DeliveryCapacityService.capacityRowsOverride =
            new List<DeveloperCapacity__mdt>{ teamPoolRow(1000) };

        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.ProjectionResult result =
                DeliveryVelocityService.getProjectedCompletion('Software_Delivery');
            Test.stopTest();

            System.assertEquals(true, result.capacityFloorApplied,
                'Near-zero history velocity + configured capacity → floor applied');
            System.assertEquals(11.54, result.capacityImpliedVelocity,
                '230.77 weekly capacity hours ÷ 20h avg item = 11.54 items/wk');
            System.assertEquals(1, result.estimatedWeeks,
                'ceil(3 remaining / 11.54) = 1 week — not the history-only 12');
            System.assertEquals(Date.today().addDays(7), result.projectedCompletionDate,
                'Projected date derives from the floored denominator');
            System.assertEquals(0.25, result.averageVelocity,
                'The observed history velocity is still reported untouched');
        }
    }

    @isTest
    static void testProjectionNoFloorWhenCmtUnconfigured() {
        // CMT-missing subscriber org: the projection must keep the PURE history
        // math (no floor fabricated from the default capacity model) — the
        // explicit-fallback contract applies to the slider, not to forecasting.
        estimateActiveItems(20);
        DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>();

        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.ProjectionResult result =
                DeliveryVelocityService.getProjectedCompletion('Software_Delivery');
            Test.stopTest();

            System.assertEquals(false, result.capacityFloorApplied,
                'No CMT rows → no capacity floor');
            System.assertEquals(0, result.capacityImpliedVelocity,
                'No configured capacity → no implied velocity');
            System.assertEquals(12, result.estimatedWeeks,
                'ceil(3 remaining / 0.25 observed) = 12 weeks — history-only behavior kept');
        }
    }

    @isTest
    static void testProjectionNoFloorWhenBacklogHasNoEstimates() {
        // Configured capacity but the remaining items carry no estimates: there is
        // no honest hours→items conversion, so the floor must not be applied.
        DeliveryCapacityService.capacityRowsOverride =
            new List<DeveloperCapacity__mdt>{ teamPoolRow(1000) };

        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.ProjectionResult result =
                DeliveryVelocityService.getProjectedCompletion('Software_Delivery');
            Test.stopTest();

            System.assertEquals(false, result.capacityFloorApplied,
                'No estimated remaining items → no hours-to-items bridge → no floor');
        }
    }

    @isTest
    static void testCapacityUtilizationMonthlyFirstRowResolution() {
        // The packaged seed row shape: monthly 1000, weekly blank → the utilization
        // panel must read 230.77 weekly (monthly × 12 / 52), not the legacy 40 default.
        DeliveryCapacityService.capacityRowsOverride =
            new List<DeveloperCapacity__mdt>{ teamPoolRow(1000) };

        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.CapacityResult result =
                DeliveryVelocityService.getCapacityUtilization('Software_Delivery');
            Test.stopTest();

            System.assertEquals(1, result.developerCount, 'One (team-pool) capacity row');
            System.assertEquals(230.77, result.totalCapacityHours,
                'Weekly capacity derives monthly-first: 1000 × 12 / 52 = 230.77');
            System.assertEquals('Delivery Team', result.developers[0].developerName,
                'Row label surfaces as the pool name');
        }
    }

    @isTest
    static void testCapacityUtilizationReadsTeamPoolSettingWhenNoRows() {
        // No DeveloperCapacity__mdt rows but a set Team Capacity Pool: the panel
        // lists the pool entries (the same rows the capacity resolver totals)
        // instead of reporting "no capacity configured".
        DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>();
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        settings.TeamPoolTxt__c = 'Alex|Lead Dev|520;Sam|Developer|260';
        upsert settings;

        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.CapacityResult result =
                DeliveryVelocityService.getCapacityUtilization('Software_Delivery');
            Test.stopTest();

            System.assertEquals(2, result.developerCount, 'One line per pool entry');
            System.assertEquals(180, result.totalCapacityHours,
                'Weekly capacity = (520 + 260) × 12 / 52 = 120 + 60');
            System.assertEquals('Alex', result.developers[0].developerName,
                'Entry name surfaces as the line name');
            System.assertEquals(0, result.developers[0].activeItemCount,
                'Pool entries carry no user id, so no active items are attributed');
        }
    }

    @isTest
    static void testGetCapacityUtilization() {
        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.CapacityResult result =
                DeliveryVelocityService.getCapacityUtilization('Software_Delivery');
            Test.stopTest();

            System.assertNotEquals(null, result, 'Capacity result must not be null');
            System.assertNotEquals(null, result.developers, 'Developers list must not be null');
            System.assert(result.totalCapacityHours >= 0, 'Total capacity must be non-negative');
            System.assert(result.utilizationPercent >= 0, 'Utilization percent must be non-negative');
        }
    }

    @isTest
    static void testGetCapacityUtilizationBlankWorkflow() {
        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.CapacityResult result =
                DeliveryVelocityService.getCapacityUtilization('');
            Test.stopTest();

            System.assertNotEquals(null, result, 'Blank workflow should default and return data');
        }
    }

    @isTest
    static void testGetVelocityDashboard() {
        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.VelocityDashboard result =
                DeliveryVelocityService.getVelocityDashboard('Software_Delivery');
            Test.stopTest();

            System.assertNotEquals(null, result, 'Dashboard must not be null');
            System.assertNotEquals(null, result.weeklyVelocity, 'Weekly velocity must not be null');
            System.assertNotEquals(null, result.projection, 'Projection must not be null');
            System.assertNotEquals(null, result.capacity, 'Capacity must not be null');
        }
    }

    @isTest
    static void testGetVelocityDashboardBlankWorkflow() {
        System.runAs(testUser) {
            Test.startTest();
            DeliveryVelocityService.VelocityDashboard result =
                DeliveryVelocityService.getVelocityDashboard('');
            Test.stopTest();

            System.assertNotEquals(null, result, 'Blank workflow should default');
        }
    }

    @isTest
    static void testBuildWeeklyBucketsEmpty() {
        System.runAs(testUser) {
            Test.startTest();
            List<DeliveryVelocityService.WeeklyVelocity> result =
                DeliveryVelocityService.buildWeeklyBuckets(new List<WorkItem__c>(), 4);
            Test.stopTest();

            System.assertNotEquals(null, result, 'Empty items should still return week buckets');
            for (DeliveryVelocityService.WeeklyVelocity wv : result) {
                System.assertEquals(0, wv.completedCount, 'Empty input should have 0 completed per week');
            }
        }
    }

    @isTest
    static void testCalculateAverageVelocityEmpty() {
        System.runAs(testUser) {
            Test.startTest();
            Decimal result = DeliveryVelocityService.calculateAverageVelocity(new List<DeliveryVelocityService.WeeklyVelocity>());
            Test.stopTest();

            System.assertEquals(0, result, 'Empty list should return 0');
        }
    }

    @isTest
    static void testCalculateAverageVelocityNull() {
        System.runAs(testUser) {
            Test.startTest();
            Decimal result = DeliveryVelocityService.calculateAverageVelocity(null);
            Test.stopTest();

            System.assertEquals(0, result, 'Null list should return 0');
        }
    }

    @isTest
    static void testCalculateAverageVelocityWithData() {
        System.runAs(testUser) {
            List<DeliveryVelocityService.WeeklyVelocity> data = new List<DeliveryVelocityService.WeeklyVelocity>();

            DeliveryVelocityService.WeeklyVelocity wv1 = new DeliveryVelocityService.WeeklyVelocity();
            wv1.completedCount = 3;
            wv1.weekLabel = '3/1';
            wv1.weekStart = Date.newInstance(2026, 3, 1);
            data.add(wv1);

            DeliveryVelocityService.WeeklyVelocity wv2 = new DeliveryVelocityService.WeeklyVelocity();
            wv2.completedCount = 5;
            wv2.weekLabel = '3/8';
            wv2.weekStart = Date.newInstance(2026, 3, 8);
            data.add(wv2);

            Test.startTest();
            Decimal result = DeliveryVelocityService.calculateAverageVelocity(data);
            Test.stopTest();

            System.assertEquals(4.0, result, 'Average of 3 and 5 should be 4.0');
        }
    }

    @isTest
    static void testWrapperClasses() {
        System.runAs(testUser) {
            // Verify all wrapper fields are accessible
            DeliveryVelocityService.WeeklyVelocity wv = new DeliveryVelocityService.WeeklyVelocity();
            wv.weekLabel = 'Test';
            wv.completedCount = 5;
            wv.weekStart = Date.today();
            System.assertEquals('Test', wv.weekLabel);

            DeliveryVelocityService.DeveloperUtilization du = new DeliveryVelocityService.DeveloperUtilization();
            du.developerName = 'Dev 1';
            du.developerId = 'abc123';
            du.weeklyCapacityHours = 40;
            du.allocationPercent = 80;
            du.allocatedHours = 32;
            du.activeItemCount = 3;
            System.assertEquals('Dev 1', du.developerName);

            DeliveryVelocityService.ProjectionResult pr = new DeliveryVelocityService.ProjectionResult();
            pr.remainingItems = 10;
            pr.averageVelocity = 2.5;
            pr.estimatedWeeks = 4;
            pr.projectedCompletionDate = Date.today().addDays(28);
            System.assertEquals(10, pr.remainingItems);

            DeliveryVelocityService.CapacityResult cr = new DeliveryVelocityService.CapacityResult();
            cr.totalCapacityHours = 160;
            cr.allocatedHours = 120;
            cr.utilizationPercent = 75;
            cr.developerCount = 4;
            cr.developers = new List<DeliveryVelocityService.DeveloperUtilization>();
            System.assertEquals(160, cr.totalCapacityHours);

            DeliveryVelocityService.VelocityDashboard vd = new DeliveryVelocityService.VelocityDashboard();
            vd.weeklyVelocity = new List<DeliveryVelocityService.WeeklyVelocity>();
            vd.projection = pr;
            vd.capacity = cr;
            System.assertNotEquals(null, vd.weeklyVelocity);
        }
    }
}
