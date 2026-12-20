/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryCapacityService (DECISION-G3, Wave 5). Covers the
 *               explicit no-CMT fallback (3 × 160 = 480 h/mo — never near-zero),
 *               team-pool and per-developer row aggregation, monthly-first row
 *               resolution, allocation scaling, the workflow-type filter, and the
 *               precedence chain (DeveloperCapacity__mdt rows → the Team Capacity
 *               Pool setting → the explicit default).
 *               DeveloperCapacity__mdt rows cannot be inserted via DML (and packaged
 *               seed rows ARE visible to tests), so every test injects rows through
 *               the capacityRowsOverride seam for determinism.
 * @author Cloud Nimbus LLC
 */
@IsTest
private class DeliveryCapacityServiceTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    private static DeveloperCapacity__mdt teamRow(Decimal monthlyHours, String workflowType) {
        return new DeveloperCapacity__mdt(
            Label = 'Delivery Team',
            DeveloperName = 'Delivery_Team',
            MonthlyCapacityHoursNumber__c = monthlyHours,
            AllocationPercentNumber__c = 100,
            WorkflowTypeNameTxt__c = workflowType
        );
    }

    /**
     * @description Builds a syntactically valid but nonexistent User Id for text fields.
     * @param n Distinguishing suffix.
     * @return A 15-character User-prefixed Id string.
     */
    private static String fakeUserId(Integer n) {
        return User.SObjectType.getDescribe().getKeyPrefix() + String.valueOf(n).leftPad(12, '0');
    }

    private static DeveloperCapacity__mdt devRow(String name, String userId, Decimal weeklyHours, Decimal allocPct) {
        return new DeveloperCapacity__mdt(
            Label = name,
            DeveloperName = name.replace(' ', '_'),
            DeveloperUserIdTxt__c = userId,
            WeeklyCapacityHoursNumber__c = weeklyHours,
            AllocationPercentNumber__c = allocPct,
            WorkflowTypeNameTxt__c = 'Software_Delivery'
        );
    }

    @IsTest
    static void testFallbackWhenNoRowsIsExplicitAndNotNearZero() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>();

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap = DeliveryCapacityService.getTeamCapacity(null);
            Test.stopTest();

            System.assertEquals(false, cap.isConfigured,
                'No CMT rows → the documented fallback, flagged unconfigured');
            System.assertEquals(480, cap.monthlyCapacityHours,
                'Fallback = 3 developer-equivalents × 160 h/mo — the historical slider model');
            System.assertEquals(3, cap.developerEquivalents, 'Fallback dev-equivalents = 3');
            System.assertEquals(160, cap.perDeveloperMonthlyHours, 'Fallback per-dev = 160 h/mo');
            System.assert(cap.weeklyCapacityHours > 100,
                'Fallback weekly hours derive from 480/mo — NEVER a silent near-zero');
            System.assert(cap.sourceLabel.containsIgnoreCase('default'),
                'Fallback source label declares itself a default');
            System.assertEquals(DeliveryCapacityService.SOURCE_DEFAULT, cap.source,
                'Fallback source key is the default');
        }
    }

    @IsTest
    static void testTeamPoolRowSeedShape() {
        System.runAs(testUser) {
            // A single team-pool row, 1000 h/mo (the
            // TeamPool convention "Delivery Team|Development|1000").
            DeliveryCapacityService.capacityRowsOverride =
                new List<DeveloperCapacity__mdt>{ teamRow(1000, 'Software_Delivery') };

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap =
                DeliveryCapacityService.getTeamCapacity('Software_Delivery');
            Test.stopTest();

            System.assertEquals(true, cap.isConfigured, 'CMT rows present → configured');
            System.assertEquals(1000, cap.monthlyCapacityHours, 'Monthly = the seeded 1000');
            System.assertEquals(6, cap.developerEquivalents,
                'Team-pool row → round(1000 / 160) = 6 dev-equivalents');
            System.assertEquals(166.67, cap.perDeveloperMonthlyHours,
                '1000 / 6 dev-equivalents = 166.67 h/mo per step');
            System.assertEquals(230.77, cap.weeklyCapacityHours,
                'Weekly = monthly × 12 / 52 = 230.77');
        }
    }

    @IsTest
    static void testPerDeveloperRowsCountOneEach() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>{
                devRow('Dev One', fakeUserId(1), 40, 100),
                devRow('Dev Two', fakeUserId(2), 40, 100)
            };

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap =
                DeliveryCapacityService.getTeamCapacity('Software_Delivery');
            Test.stopTest();

            System.assertEquals(2, cap.developerEquivalents,
                'Per-developer rows count 1 each regardless of hours');
            // 40 h/wk × 52/12 = 173.33 monthly each → 346.67 team.
            System.assertEquals(346.67, cap.monthlyCapacityHours.setScale(2),
                'Legacy weekly rows convert at 52/12 weeks per month');
        }
    }

    @IsTest
    static void testAllocationPercentScalesCapacity() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>{
                devRow('Half Timer', fakeUserId(3), 40, 50)
            };

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap =
                DeliveryCapacityService.getTeamCapacity('Software_Delivery');
            Test.stopTest();

            // 40 × 52/12 = 173.33 × 50% = 86.67.
            System.assertEquals(86.67, cap.monthlyCapacityHours.setScale(2),
                'AllocationPercentNumber__c scales effective monthly capacity');
        }
    }

    @IsTest
    static void testWorkflowTypeFilterAndBlankMeansAll() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>{
                teamRow(1000, 'Software_Delivery'),
                teamRow(500, 'Other_Workflow')
            };

            Test.startTest();
            DeliveryCapacityService.TeamCapacity swOnly =
                DeliveryCapacityService.getTeamCapacity('Software_Delivery');
            DeliveryCapacityService.TeamCapacity all =
                DeliveryCapacityService.getTeamCapacity(null);
            Test.stopTest();

            System.assertEquals(1000, swOnly.monthlyCapacityHours,
                'Workflow filter keeps only matching rows');
            System.assertEquals(1500, all.monthlyCapacityHours,
                'Blank workflowType = whole-org capacity (the buyer slider scope)');
        }
    }

    @IsTest
    static void testRowResolutionMonthlyFirstThenWeeklyThenDefault() {
        System.runAs(testUser) {
            DeveloperCapacity__mdt monthlyRow = teamRow(1000, 'Software_Delivery');
            DeveloperCapacity__mdt weeklyRow = devRow('Weekly Dev', fakeUserId(4), 40, 100);
            DeveloperCapacity__mdt emptyRow = new DeveloperCapacity__mdt(
                Label = 'Empty Row',
                DeveloperName = 'Empty_Row',
                WorkflowTypeNameTxt__c = 'Software_Delivery'
            );

            Test.startTest();
            Decimal fromMonthly = DeliveryCapacityService.weeklyHoursForRow(monthlyRow);
            Decimal fromWeekly = DeliveryCapacityService.weeklyHoursForRow(weeklyRow);
            Decimal fromDefault = DeliveryCapacityService.weeklyHoursForRow(emptyRow);
            Test.stopTest();

            System.assertEquals(230.77, fromMonthly,
                'Monthly wins when set: 1000 × 12 / 52 = 230.77 weekly');
            System.assertEquals(40, fromWeekly, 'Weekly used when monthly is absent');
            System.assertEquals(40, fromDefault, 'Neither set → legacy 40 h/wk default');
        }
    }

    @IsTest
    static void testQueryRowsOverrideFiltersByWorkflow() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>{
                teamRow(1000, 'Software_Delivery'),
                teamRow(500, 'Other_Workflow')
            };

            Test.startTest();
            List<DeveloperCapacity__mdt> sw = DeliveryCapacityService.queryRows('Software_Delivery');
            List<DeveloperCapacity__mdt> all = DeliveryCapacityService.queryRows('');
            Test.stopTest();

            System.assertEquals(1, sw.size(), 'Override rows honor the workflow filter');
            System.assertEquals(2, all.size(), 'Blank filter returns every override row');
        }
    }

    // ── Precedence chain: DeveloperCapacity__mdt → Team Capacity Pool → default ──

    /**
     * @description Writes the Team Capacity Pool setting for the running test.
     * @param value The 'Name|Role|HoursPerMonth;...' value to store.
     */
    private static void setTeamPool(String value) {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        settings.TeamPoolTxt__c = value;
        upsert settings;
    }

    /**
     * @description Sums the hours of a resolved pool.
     * @param members Pool lines.
     * @return Total monthly hours.
     */
    private static Decimal poolHours(List<DeliveryCapacityService.PoolMember> members) {
        Decimal total = 0;
        for (DeliveryCapacityService.PoolMember member : members) {
            total += member.hoursPerMonth;
        }
        return total;
    }

    @IsTest
    static void testTeamPoolSettingAnswersWhenNoRows() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>();
            setTeamPool('Alex|Lead Dev|80; Sam|SFDC Dev|45.5 ;bad-entry;|NoName|10;Cy|Zero|0');

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap = DeliveryCapacityService.getTeamCapacity(null);
            DeliveryCapacityService.TeamCapacity scoped =
                DeliveryCapacityService.getTeamCapacity('Software_Delivery');
            List<DeliveryCapacityService.PoolMember> pool = DeliveryCapacityService.getTeamPoolMembers();
            Test.stopTest();

            System.assertEquals(true, cap.isConfigured, 'A set Team Capacity Pool is configured capacity');
            System.assertEquals(DeliveryCapacityService.SOURCE_TEAM_POOL, cap.source,
                'No CMT rows + a set pool → the setting answers');
            System.assert(cap.sourceLabel.contains('Team Capacity Pool'),
                'Source label names the setting');
            System.assertEquals(125.5, cap.monthlyCapacityHours,
                'Two well-formed entries total 80 + 45.5; malformed entries are skipped');
            System.assertEquals(2, cap.developerEquivalents,
                'Each sub-160h entry counts as one developer-equivalent');
            System.assertEquals(125.5, scoped.monthlyCapacityHours,
                'The pool setting is org-wide: a workflow scope gets the same pool');
            System.assertEquals(2, pool.size(), 'Pool lists the two parsed members');
            System.assertEquals('Lead Dev', pool[0].role, 'Pool keeps the entry role');
            System.assertEquals(cap.monthlyCapacityHours, poolHours(pool),
                'Pool lines sum to the resolved total');
        }
    }

    @IsTest
    static void testTeamPoolAggregateEntryUsesDevMonthUnit() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>();
            setTeamPool('Delivery Team|Development|1000');

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap = DeliveryCapacityService.getTeamCapacity(null);
            Test.stopTest();

            System.assertEquals(1000, cap.monthlyCapacityHours, 'Single whole-team entry carries its hours');
            System.assertEquals(6, cap.developerEquivalents,
                'A whole-team entry translates like a team-pool row: round(1000 / 160) = 6');
        }
    }

    @IsTest
    static void testDeveloperCapacityRowsWinOverTeamPoolSetting() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>{
                teamRow(1000, 'Software_Delivery'),
                devRow('Half Timer', fakeUserId(5), 40, 50)
            };
            setTeamPool('Alex|Lead Dev|80');

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap = DeliveryCapacityService.getTeamCapacity(null);
            DeliveryCapacityService.TeamCapacity otherScope =
                DeliveryCapacityService.getTeamCapacity('Other_Workflow');
            List<DeliveryCapacityService.PoolMember> pool = DeliveryCapacityService.getTeamPoolMembers();
            Test.stopTest();

            System.assertEquals(DeliveryCapacityService.SOURCE_DEVELOPER_CAPACITY, cap.source,
                'CMT rows exist → they answer and the setting is ignored');
            // 1000 + (40 × 52/12 × 50%) = 1086.67.
            System.assertEquals(1086.67, cap.monthlyCapacityHours, 'Total comes from the CMT rows only');
            System.assertEquals(2, pool.size(), 'Pool lists one line per CMT row');
            System.assertEquals('Team', pool[0].role, 'A row with no user id is a team line');
            System.assertEquals('Developer', pool[1].role, 'A row with a user id is a developer line');
            System.assertEquals(cap.monthlyCapacityHours, poolHours(pool),
                'Pool lines sum to the resolved total');
            System.assertEquals(false, otherScope.isConfigured,
                'A scope with no rows gets the default, never the ignored setting');
            System.assertEquals(DeliveryCapacityService.SOURCE_DEFAULT, otherScope.source,
                'The default declares itself');
            System.assertEquals(480, otherScope.monthlyCapacityHours, 'Default stays 3 × 160');
        }
    }

    @IsTest
    static void testNothingConfiguredPoolIsOneNamelessDefaultLine() {
        System.runAs(testUser) {
            DeliveryCapacityService.capacityRowsOverride = new List<DeveloperCapacity__mdt>();

            Test.startTest();
            DeliveryCapacityService.TeamCapacity cap = DeliveryCapacityService.getTeamCapacity(null);
            List<DeliveryCapacityService.PoolMember> pool = DeliveryCapacityService.getTeamPoolMembers();
            List<DeveloperCapacity__mdt> rows = DeliveryCapacityService.resolveRows(null);
            Test.stopTest();

            System.assertEquals(DeliveryCapacityService.SOURCE_DEFAULT, cap.source, 'Nothing configured → default');
            System.assertEquals(0, rows.size(), 'The default carries no rows');
            System.assertEquals(1, pool.size(), 'The pool is never empty');
            System.assertEquals('Delivery Team', pool[0].name, 'Default line is a role label, not a person');
            System.assertEquals(cap.monthlyCapacityHours, pool[0].hoursPerMonth,
                'Default line carries the same 480 h/mo the capacity result reports');
        }
    }
}
