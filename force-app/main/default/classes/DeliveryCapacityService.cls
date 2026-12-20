/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Single source of truth for team capacity (DECISION-G3, Wave 5).
 *               Every capacity-reading surface resolves through this class so the
 *               numbers cannot drift: the buyer capacity slider
 *               (deliveryCapacityForecast), the velocity projection's capacity floor
 *               and the velocity dashboard's utilization panel
 *               (DeliveryVelocityService), and the gantt's Pace dial / Team Capacity
 *               modal (DeliveryGanttController.getTeamPool).
 *
 *               PRECEDENCE CHAIN (one source per org, never a blend):
 *               1. `DeveloperCapacity__mdt` — if the org has ANY rows, they are the
 *                  capacity store: one row per developer (DeveloperUserIdTxt__c set)
 *                  or per team pool (no user id), MonthlyCapacityHoursNumber__c being
 *                  the canonical number. The Team Capacity Pool setting is ignored.
 *               2. `DeliveryHubSettings__c.TeamPoolTxt__c` — only when the org has NO
 *                  DeveloperCapacity__mdt rows: 'Name|Role|HoursPerMonth' entries
 *                  separated by ';'. Orgs that already set it keep working untouched.
 *               3. The explicit default — 3 developer-equivalents × 160 h/dev-month =
 *                  480 h/mo, flagged isConfigured=false so consumers can label the
 *                  number as a default. Never a silent near-zero.
 *               TeamCapacity.source / sourceLabel say which link answered.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexDoc, PMD.AvoidGlobalModifier, PMD.CyclomaticComplexity')
global with sharing class DeliveryCapacityService {

    /** @description Average weeks per month (52 / 12) for monthly ↔ weekly conversion. */
    private static final Decimal WEEKS_PER_MONTH = 52.0 / 12.0;

    /** @description Percent divisor for AllocationPercentNumber__c scaling. */
    private static final Decimal PERCENT_DIVISOR = 100.0;

    /** @description Max length of a custom metadata record Label. */
    private static final Integer LABEL_MAX_LENGTH = 40;

    /** @description Legacy default when a row has neither monthly nor weekly hours. */
    private static final Decimal DEFAULT_WEEKLY_HOURS = 40;

    /** @description Modeling unit for developer-equivalents — one dev-month ≈ 160h
     *               (the buyer slider's historical hardcoded unit, kept as the unit
     *               so team-pool rows translate into a sensible slider scale). */
    @TestVisible
    private static final Decimal HOURS_PER_DEV_MONTH = 160;

    /** @description Dev-equivalents in the explicit no-CMT fallback (3 × 160 = 480 h/mo
     *               — the slider's historical default, NOT a near-zero). */
    @TestVisible
    private static final Integer FALLBACK_DEVELOPER_EQUIVALENTS = 3;

    /** @description TeamCapacity.source value: DeveloperCapacity__mdt rows answered. */
    public static final String SOURCE_DEVELOPER_CAPACITY = 'DeveloperCapacity';

    /** @description TeamCapacity.source value: the Team Capacity Pool setting answered. */
    public static final String SOURCE_TEAM_POOL = 'TeamPool';

    /** @description TeamCapacity.source value: nothing configured, explicit default. */
    public static final String SOURCE_DEFAULT = 'Default';

    /** @description Separator between entries in TeamPoolTxt__c. */
    private static final String POOL_ENTRY_SEPARATOR = ';';

    /** @description Regex separator between the parts of one TeamPoolTxt__c entry. */
    private static final String POOL_PART_SEPARATOR = '\\|';

    /** @description Parts in one TeamPoolTxt__c entry: Name|Role|HoursPerMonth. */
    private static final Integer POOL_ENTRY_PARTS = 3;

    /** @description Name of the single nameless line that stands in for the team
     *               when nothing is configured (a role label, never a person). */
    private static final String DEFAULT_MEMBER_NAME = 'Delivery Team';

    /** @description Role of the nameless default line. */
    private static final String DEFAULT_MEMBER_ROLE = 'Delivery';

    /** @description Role shown for a per-developer DeveloperCapacity__mdt row. */
    private static final String ROLE_DEVELOPER = 'Developer';

    /** @description Role shown for a team-pool DeveloperCapacity__mdt row. */
    private static final String ROLE_TEAM = 'Team';

    /** @description Test injection point — DeveloperCapacity__mdt rows cannot be
     *               inserted with DML in unit tests, and packaged seed rows ARE
     *               visible to tests, so deterministic tests inject here (empty
     *               list = simulate an unconfigured subscriber org). */
    @TestVisible
    private static List<DeveloperCapacity__mdt> capacityRowsOverride;

    /** @description One line of the resolved team pool — a developer, a named
     *               member, or a whole-team line — with its effective monthly hours. */
    public class PoolMember {
        /** @description Display name (CMT row label, setting entry name, or the default line). */
        public String name;
        /** @description Role label (free text). */
        public String role;
        /** @description Effective (allocation-scaled) capacity hours per month. */
        public Decimal hoursPerMonth;
    }

    /** @description The capacity rows that answer a scope, plus which link of the
     *               precedence chain produced them. Team Capacity Pool entries are
     *               carried as in-memory DeveloperCapacity__mdt rows so every consumer
     *               aggregates one shape. */
    public class ResolvedCapacity {
        /** @description Rows for the scope; empty = the explicit default applies. */
        public List<DeveloperCapacity__mdt> rows;
        /** @description One of the SOURCE_* constants. */
        public String source;
    }

    /** @description Aggregated team capacity returned to LWC + Apex consumers. */
    global class TeamCapacity {
        /** @description Total effective team capacity, hours per month (allocation-scaled). */
        @AuraEnabled global Decimal monthlyCapacityHours;
        /** @description Total effective team capacity, hours per week (monthly × 12 / 52). */
        @AuraEnabled global Decimal weeklyCapacityHours;
        /** @description Developer-equivalents: per-dev rows count 1 each; team-pool rows
         *               count round(rowMonthly / 160), min 1. Drives the slider scale. */
        @AuraEnabled global Integer developerEquivalents;
        /** @description monthlyCapacityHours ÷ developerEquivalents — the slider's per-step size. */
        @AuraEnabled global Decimal perDeveloperMonthlyHours;
        /** @description true = numbers come from DeveloperCapacity__mdt rows or the
         *               Team Capacity Pool setting; false = the documented explicit
         *               fallback (3 × 160 h/mo). */
        @AuraEnabled global Boolean isConfigured;
        /** @description Human-readable provenance for UI labels. */
        @AuraEnabled global String sourceLabel;
        /** @description Which link of the precedence chain answered: 'DeveloperCapacity',
         *               'TeamPool' or 'Default' (the SOURCE_* constants). */
        @AuraEnabled public String source;
    }

    /**
     * @description Resolves the org's team capacity through the precedence chain:
     *              DeveloperCapacity__mdt rows → the Team Capacity Pool setting →
     *              the explicit default.
     * @param workflowType Optional WorkflowType__mdt DeveloperName filter (e.g.
     *                     'Software_Delivery'). Blank = all rows (whole-org capacity,
     *                     the buyer slider's and the gantt's scope). The filter only
     *                     applies to DeveloperCapacity__mdt rows; the Team Capacity
     *                     Pool setting is org-wide.
     * @return TeamCapacity — configured when rows answer the scope, else the explicit
     *         documented fallback (isConfigured=false). Never null, never near-zero.
     */
    @AuraEnabled(cacheable=true)
    global static TeamCapacity getTeamCapacity(String workflowType) {
        try {
            ResolvedCapacity resolved = resolve(workflowType);
            if (resolved.rows.isEmpty()) {
                return fallbackCapacity(resolved.source);
            }

            Decimal monthlyTotal = 0;
            Integer devEquivalents = 0;
            for (DeveloperCapacity__mdt row : resolved.rows) {
                Decimal rowMonthly = monthlyHoursForRow(row);
                monthlyTotal += rowMonthly;
                devEquivalents += devEquivalentsForRow(row, rowMonthly);
            }
            devEquivalents = Math.max(devEquivalents, 1);

            TeamCapacity result = new TeamCapacity();
            result.monthlyCapacityHours = monthlyTotal.setScale(2, System.RoundingMode.HALF_UP);
            result.weeklyCapacityHours = (monthlyTotal / WEEKS_PER_MONTH).setScale(2, System.RoundingMode.HALF_UP);
            result.developerEquivalents = devEquivalents;
            result.perDeveloperMonthlyHours = (monthlyTotal / devEquivalents).setScale(2, System.RoundingMode.HALF_UP);
            result.isConfigured = true;
            result.source = resolved.source;
            result.sourceLabel = configuredSourceLabel(resolved.source, resolved.rows.size());
            return result;
        } catch (AuraHandledException ahe) {
            throw ahe;
        } catch (Exception e) {
            AuraHandledException ahe = new AuraHandledException(e.getMessage());
            ahe.setMessage(e.getMessage());
            throw ahe;
        }
    }

    /**
     * @description Walks the precedence chain for a scope. The source is chosen
     *              per ORG, not per scope: once any DeveloperCapacity__mdt row
     *              exists the Team Capacity Pool setting is ignored, so a workflow
     *              scope with no rows gets the explicit default rather than a
     *              second, competing source.
     * @param workflowType Optional WorkflowTypeNameTxt__c filter; blank = all rows.
     * @return The rows answering the scope (possibly empty) and their source.
     */
    public static ResolvedCapacity resolve(String workflowType) {
        ResolvedCapacity resolved = new ResolvedCapacity();
        List<DeveloperCapacity__mdt> allRows = queryRows(null);
        if (!allRows.isEmpty()) {
            resolved.source = SOURCE_DEVELOPER_CAPACITY;
            resolved.rows = filterRows(allRows, workflowType);
            return resolved;
        }
        List<PoolMember> pool = parseTeamPoolSetting();
        resolved.source = pool.isEmpty() ? SOURCE_DEFAULT : SOURCE_TEAM_POOL;
        resolved.rows = new List<DeveloperCapacity__mdt>();
        for (PoolMember member : pool) {
            resolved.rows.add(new DeveloperCapacity__mdt(
                Label = member.name.left(LABEL_MAX_LENGTH),
                MonthlyCapacityHoursNumber__c = member.hoursPerMonth,
                AllocationPercentNumber__c = PERCENT_DIVISOR
            ));
        }
        return resolved;
    }

    /**
     * @description The rows every row-level consumer (the velocity utilization
     *              panel) should iterate: the same rows getTeamCapacity totals.
     * @param workflowType Optional WorkflowTypeNameTxt__c filter; blank = all rows.
     * @return Rows answering the scope; empty when the explicit default applies.
     */
    public static List<DeveloperCapacity__mdt> resolveRows(String workflowType) {
        return resolve(workflowType).rows;
    }

    /**
     * @description The whole-org team pool as named lines, for surfaces that list
     *              members (the gantt's Team Capacity modal). Its hours sum to
     *              getTeamCapacity(null).monthlyCapacityHours. Never empty: with
     *              nothing configured it is one nameless line carrying the explicit
     *              default, so a consumer never falls back to a roster of its own.
     * @return The resolved pool, at least one line.
     */
    public static List<PoolMember> getTeamPoolMembers() {
        ResolvedCapacity resolved = resolve(null);
        if (resolved.source == SOURCE_TEAM_POOL) {
            return parseTeamPoolSetting();
        }
        List<PoolMember> members = new List<PoolMember>();
        for (DeveloperCapacity__mdt row : resolved.rows) {
            members.add(newMember(
                row.Label,
                String.isNotBlank(row.DeveloperUserIdTxt__c) ? ROLE_DEVELOPER : ROLE_TEAM,
                monthlyHoursForRow(row).setScale(2, System.RoundingMode.HALF_UP)
            ));
        }
        if (members.isEmpty()) {
            members.add(defaultPoolMember());
        }
        return members;
    }

    /**
     * @description The single nameless line that stands in for the team when
     *              nothing is configured: a role label (never a person) carrying
     *              the explicit default, 3 × 160 = 480 h/mo.
     * @return The default pool line.
     */
    public static PoolMember defaultPoolMember() {
        return newMember(DEFAULT_MEMBER_NAME, DEFAULT_MEMBER_ROLE,
            HOURS_PER_DEV_MONTH * FALLBACK_DEVELOPER_EQUIVALENTS);
    }

    /**
     * @description Parses DeliveryHubSettings__c.TeamPoolTxt__c — entries separated
     *              by ';', each 'Name|Role|HoursPerMonth'. Malformed, nameless and
     *              non-positive entries are skipped; a blank or unreadable setting
     *              yields an empty list (never throws).
     * @return Parsed members; empty when the setting is unset or unusable.
     */
    public static List<PoolMember> parseTeamPoolSetting() {
        List<PoolMember> members = new List<PoolMember>();
        try {
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            String raw = settings == null ? null : settings.TeamPoolTxt__c;
            if (String.isBlank(raw)) {
                return members;
            }
            for (String entry : raw.split(POOL_ENTRY_SEPARATOR)) {
                PoolMember member = parseTeamPoolEntry(entry);
                if (member != null) {
                    members.add(member);
                }
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN,
                '[DeliveryCapacityService.parseTeamPoolSetting] parse failed: ' + e.getMessage());
            members.clear();
        }
        return members;
    }

    /**
     * @description Parses one 'Name|Role|HoursPerMonth' entry.
     * @param entry One entry of the Team Capacity Pool setting.
     * @return The member, or null when the entry is malformed, nameless, or
     *         carries no positive hours.
     */
    private static PoolMember parseTeamPoolEntry(String entry) {
        List<String> parts = entry.trim().split(POOL_PART_SEPARATOR);
        if (parts.size() < POOL_ENTRY_PARTS || String.isBlank(parts[0])) {
            return null;
        }
        Decimal hours;
        try {
            hours = Decimal.valueOf(parts[2].trim());
        } catch (TypeException e) {
            return null;
        }
        return hours > 0 ? newMember(parts[0].trim(), parts[1].trim(), hours) : null;
    }

    /**
     * @description Builds one pool line.
     * @param name Display name.
     * @param role Role label.
     * @param hoursPerMonth Effective monthly hours.
     * @return The populated PoolMember.
     */
    private static PoolMember newMember(String name, String role, Decimal hoursPerMonth) {
        PoolMember member = new PoolMember();
        member.name = name;
        member.role = role;
        member.hoursPerMonth = hoursPerMonth;
        return member;
    }

    /**
     * @description Provenance label for a configured (non-default) result.
     * @param source SOURCE_DEVELOPER_CAPACITY or SOURCE_TEAM_POOL.
     * @param count Number of rows / entries that answered.
     * @return Human-readable source label.
     */
    private static String configuredSourceLabel(String source, Integer count) {
        if (source == SOURCE_TEAM_POOL) {
            return 'Team Capacity Pool setting (' + count + ' ' + (count == 1 ? 'entry' : 'entries') + ')';
        }
        return 'DeveloperCapacity__mdt (' + count + ' ' + recordNoun(count) + ')';
    }

    /**
     * @description Applies the workflow-type filter to a row list in memory.
     * @param rows Rows to filter.
     * @param workflowType Optional WorkflowTypeNameTxt__c filter; blank = keep all.
     * @return The matching rows.
     */
    private static List<DeveloperCapacity__mdt> filterRows(List<DeveloperCapacity__mdt> rows, String workflowType) {
        if (String.isBlank(workflowType)) {
            return rows;
        }
        List<DeveloperCapacity__mdt> filtered = new List<DeveloperCapacity__mdt>();
        for (DeveloperCapacity__mdt row : rows) {
            if (row.WorkflowTypeNameTxt__c == workflowType) {
                filtered.add(row);
            }
        }
        return filtered;
    }

    /**
     * @description Dev-equivalents one row contributes. A per-developer row is one
     *              developer, whatever its hours; a team-pool row translates at the
     *              160 h/dev-month unit, minimum 1.
     * @param row A DeveloperCapacity__mdt row.
     * @param rowMonthly The row's resolved monthly hours.
     * @return Dev-equivalents for this row (at least 1).
     */
    private static Integer devEquivalentsForRow(DeveloperCapacity__mdt row, Decimal rowMonthly) {
        if (String.isNotBlank(row.DeveloperUserIdTxt__c)) {
            return 1;
        }
        Long eq = (rowMonthly / HOURS_PER_DEV_MONTH).round(System.RoundingMode.HALF_UP);
        return Math.max(eq.intValue(), 1);
    }

    /**
     * @description Singular/plural noun for the provenance label.
     * @param count Number of rows.
     * @return 'record' or 'records'.
     */
    private static String recordNoun(Integer count) {
        return count == 1 ? 'record' : 'records';
    }

    /**
     * @description The explicit fallback: 3 developer-equivalents × 160 h/mo
     *              = 480 h/mo — the buyer slider's historical hardcoded model.
     *              Deliberately NOT near-zero (the pre-G3 velocity-utilization
     *              panel read empty CMT as zeros — that silent near-zero is exactly
     *              what DECISION-G3 retires).
     * @param resolvedSource The source the chain settled on: SOURCE_DEFAULT when
     *                       nothing is configured, SOURCE_DEVELOPER_CAPACITY when
     *                       the org has rows but none for the requested scope.
     * @return The default TeamCapacity, isConfigured=false.
     */
    private static TeamCapacity fallbackCapacity(String resolvedSource) {
        TeamCapacity result = new TeamCapacity();
        result.developerEquivalents = FALLBACK_DEVELOPER_EQUIVALENTS;
        result.perDeveloperMonthlyHours = HOURS_PER_DEV_MONTH;
        result.monthlyCapacityHours = HOURS_PER_DEV_MONTH * FALLBACK_DEVELOPER_EQUIVALENTS;
        result.weeklyCapacityHours = (result.monthlyCapacityHours / WEEKS_PER_MONTH)
            .setScale(2, System.RoundingMode.HALF_UP);
        result.isConfigured = false;
        result.source = SOURCE_DEFAULT;
        result.sourceLabel = resolvedSource == SOURCE_DEVELOPER_CAPACITY
            ? 'Default (no DeveloperCapacity records for this workflow type)'
            : 'Default (no DeveloperCapacity records or Team Capacity Pool setting configured)';
        return result;
    }

    /**
     * @description Raw DeveloperCapacity__mdt rows for a workflow scope. The shared
     *              query every capacity consumer goes through (velocity utilization
     *              included) so filters and test injection stay in one place.
     * @param workflowType Optional WorkflowTypeNameTxt__c filter; blank = all rows.
     * @return Matching rows; empty list when the org has none (fallback territory).
     */
    @SuppressWarnings('PMD.ApexCRUDViolation')
    public static List<DeveloperCapacity__mdt> queryRows(String workflowType) {
        if (capacityRowsOverride != null) {
            return filterRows(capacityRowsOverride, workflowType);
        }
        if (String.isBlank(workflowType)) {
            return [
                SELECT Label, DeveloperUserIdTxt__c, WeeklyCapacityHoursNumber__c,
                       MonthlyCapacityHoursNumber__c, AllocationPercentNumber__c,
                       WorkflowTypeNameTxt__c
                FROM DeveloperCapacity__mdt
                WITH SYSTEM_MODE
            ];
        }
        return [
            SELECT Label, DeveloperUserIdTxt__c, WeeklyCapacityHoursNumber__c,
                   MonthlyCapacityHoursNumber__c, AllocationPercentNumber__c,
                   WorkflowTypeNameTxt__c
            FROM DeveloperCapacity__mdt
            WHERE WorkflowTypeNameTxt__c = :workflowType
            WITH SYSTEM_MODE
        ];
    }

    /**
     * @description One row's UNSCALED weekly hours (allocation NOT applied — the
     *              utilization panel applies allocation itself). Monthly is the
     *              canonical number and wins; weekly is accepted for legacy rows;
     *              neither → the legacy 40 h/wk default.
     * @param row A DeveloperCapacity__mdt row.
     * @return Weekly capacity hours for the row.
     */
    public static Decimal weeklyHoursForRow(DeveloperCapacity__mdt row) {
        if (row.MonthlyCapacityHoursNumber__c != null && row.MonthlyCapacityHoursNumber__c > 0) {
            return (row.MonthlyCapacityHoursNumber__c / WEEKS_PER_MONTH)
                .setScale(2, System.RoundingMode.HALF_UP);
        }
        if (row.WeeklyCapacityHoursNumber__c != null && row.WeeklyCapacityHoursNumber__c > 0) {
            return row.WeeklyCapacityHoursNumber__c;
        }
        return DEFAULT_WEEKLY_HOURS;
    }

    /**
     * @description One row's EFFECTIVE monthly hours — monthly-first resolution
     *              (monthly wins; else weekly × 52/12; else 40 h/wk default), then
     *              scaled by AllocationPercentNumber__c (null → 100%).
     * @param row A DeveloperCapacity__mdt row.
     * @return Allocation-scaled monthly capacity hours for the row.
     */
    public static Decimal monthlyHoursForRow(DeveloperCapacity__mdt row) {
        Decimal monthly;
        if (row.MonthlyCapacityHoursNumber__c != null && row.MonthlyCapacityHoursNumber__c > 0) {
            monthly = row.MonthlyCapacityHoursNumber__c;
        } else if (row.WeeklyCapacityHoursNumber__c != null && row.WeeklyCapacityHoursNumber__c > 0) {
            monthly = row.WeeklyCapacityHoursNumber__c * WEEKS_PER_MONTH;
        } else {
            monthly = DEFAULT_WEEKLY_HOURS * WEEKS_PER_MONTH;
        }
        Decimal allocPct = row.AllocationPercentNumber__c != null
            ? row.AllocationPercentNumber__c : PERCENT_DIVISOR;
        return monthly * (allocPct / PERCENT_DIVISOR);
    }
}
