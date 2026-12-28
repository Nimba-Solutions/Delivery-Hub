/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Scheduled job that maintains the ActivityLog__c table.
 *
 * Two responsibilities run in sequence:
 * 1. **Aggregate** — Summarizes the last 30 days of activity per Network Entity into a
 *    JSON blob on NetworkEntity__c.UsageAnalyticsJsonTxt__c and queues an outbound
 *    SyncItem__c so the vendor org receives the analytics.
 * 2. **Purge** — Batch-deletes activity log records older than the retention window
 *    (default 90 days) to prevent storage bloat.
 *
 * Schedule example (daily at 2 AM):
 *   System.schedule('Delivery Activity Log Cleanup', '0 0 2 * * ?', new DeliveryActivityLogCleanup());
 *
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.AvoidGlobalModifier')
global without sharing class DeliveryActivityLogCleanup implements Schedulable, Database.Batchable<SObject> {

    @TestVisible
    private static Integer retentionDays = 90;
    private static final Integer AGGREGATION_DAYS = 30;

    /**
     * Query rows held back from the aggregation query for the trigger chains this
     * job's own DML fires afterward (NetworkEntity__c update → field tracking SOQL,
     * SyncItem__c insert). Consuming the full 50k transaction budget up front makes
     * the first downstream trigger query throw System.LimitException.
     */
    private static final Integer QUERY_ROW_RESERVE = 5000;

    /** @description Test hook to force a specific row budget (governor state can't be simulated). */
    @TestVisible
    private static Integer rowBudgetOverrideForTest;

    // -----------------------------------------------------------------------
    // Schedulable entry point
    // -----------------------------------------------------------------------

    /**
     * @description Runs usage aggregation then kicks off the batch purge of old activity logs.
     * @param sc The SchedulableContext provided by the platform.
     */
    global void execute(SchedulableContext sc) {
        aggregateUsageAnalytics();
        Database.executeBatch(new DeliveryActivityLogCleanup(), 2000);
    }

    // -----------------------------------------------------------------------
    // Batchable — deletes records older than retention window
    // -----------------------------------------------------------------------

    /**
     * @description Returns a query locator for ActivityLog__c records older than the retention window.
     *              Field_Change records are excluded from purge unless FieldChangeRetentionDaysNumber__c
     *              is set to a positive value, in which case they are purged after that many days.
     * @param bc The BatchableContext provided by the platform.
     * @return QueryLocator targeting expired activity log records.
     */
    public Database.QueryLocator start(Database.BatchableContext bc) {
        DeliveryHubSettings__c retentionSettings = DeliveryHubSettings__c.getOrgDefaults();
        Integer logRetentionDays = retentionSettings != null && retentionSettings.ActivityLogRetentionDaysNumber__c != null
            ? (Integer) retentionSettings.ActivityLogRetentionDaysNumber__c : 90;
        DateTime cutoff = DateTime.now().addDays(-logRetentionDays);

        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getInstance();
        Decimal retentionDays = (settings != null) ? settings.FieldChangeRetentionDaysNumber__c : null;

        if (retentionDays != null && retentionDays > 0) {
            DateTime fieldChangeCutoff = DateTime.now().addDays(-retentionDays.intValue());
            return Database.getQueryLocator([
                SELECT Id
                FROM ActivityLog__c
                WHERE ((CreatedDate < :cutoff AND ActionTypePk__c != 'Field_Change')
                   OR (CreatedDate < :fieldChangeCutoff AND ActionTypePk__c = 'Field_Change'))
                AND LegalHoldDateTime__c = null
                WITH SYSTEM_MODE
            ]);
        }

        return Database.getQueryLocator([
            SELECT Id
            FROM ActivityLog__c
            WHERE CreatedDate < :cutoff
            AND ActionTypePk__c != 'Field_Change'
            AND LegalHoldDateTime__c = null
            WITH SYSTEM_MODE
        ]);
    }

    /**
     * @description Deletes a batch of expired activity log records.
     * @param bc The BatchableContext provided by the platform.
     * @param scope The list of records to delete in this batch.
     */
    public void execute(Database.BatchableContext bc, List<SObject> scope) {
        delete scope;
    }

    /**
     * @description Post-batch callback. No processing needed for this job.
     * @param bc The BatchableContext provided by the platform.
     */
    @SuppressWarnings('PMD.EmptyStatementBlock')
    public void finish(Database.BatchableContext bc) {
        // No post-processing needed
    }

    // -----------------------------------------------------------------------
    // Aggregation — builds JSON summary per Network Entity and queues sync
    // -----------------------------------------------------------------------

    /** @description Accumulates per-entity metrics during log processing. */
    @TestVisible
    private class MetricsAccumulator {
        /** @description Action type counts per entity. */
        Map<Id, Map<String, Integer>> actionCounts = new Map<Id, Map<String, Integer>>();
        /** @description Component counts per entity. */
        Map<Id, Map<String, Integer>> componentCounts = new Map<Id, Map<String, Integer>>();
        /** @description Unique user IDs per entity. */
        Map<Id, Set<String>> uniqueUsers = new Map<Id, Set<String>>();
        /** @description Total action count per entity. */
        Map<Id, Integer> totals = new Map<Id, Integer>();
    }

    /**
     * @description Summarizes the last 30 days of ActivityLog__c activity per Network
     *              Entity into a JSON blob on NetworkEntity__c.UsageAnalyticsJsonTxt__c
     *              and queues an outbound SyncItem__c so the vendor org receives the
     *              analytics. Public so DeliveryHubScheduler can invoke it from the
     *              gated daily sub-job (EnableActivityLogCleanupDateTime__c) — the
     *              Schedulable execute() also calls it for the standalone-cron path.
     */
    public static void aggregateUsageAnalytics() {
        DateTime since = DateTime.now().addDays(-AGGREGATION_DAYS);
        MetricsAccumulator acc = new MetricsAccumulator();

        collectLogMetrics(since, acc);

        if (acc.totals.isEmpty()) {
            return;
        }

        buildSummariesAndSync(acc);
    }

    // -----------------------------------------------------------------------
    // Private helpers
    // -----------------------------------------------------------------------

    private static void collectLogMetrics(DateTime since, MetricsAccumulator acc) {
        Integer rowBudget = rowBudgetOverrideForTest != null
            ? rowBudgetOverrideForTest
            : computeRowBudget(Limits.getLimitQueryRows(), Limits.getQueryRows());
        if (rowBudget <= 0) {
            return;
        }

        for (ActivityLog__c log : [
            SELECT NetworkEntityLookup__c, ActionTypePk__c, ComponentNameTxt__c, UserIdTxt__c
            FROM ActivityLog__c
            WHERE CreatedDate >= :since
            AND NetworkEntityLookup__c != null
            WITH SYSTEM_MODE
            ORDER BY NetworkEntityLookup__c
            LIMIT :rowBudget
        ]) {
            Id entId = log.NetworkEntityLookup__c;

            acc.totals.put(entId, (acc.totals.containsKey(entId) ? acc.totals.get(entId) : 0) + 1);

            incrementBucket(acc.actionCounts, entId,
                String.isNotBlank(log.ActionTypePk__c) ? log.ActionTypePk__c : 'Unknown');

            incrementBucket(acc.componentCounts, entId,
                String.isNotBlank(log.ComponentNameTxt__c) ? log.ComponentNameTxt__c : 'Unknown');

            if (!acc.uniqueUsers.containsKey(entId)) {
                acc.uniqueUsers.put(entId, new Set<String>());
            }
            if (String.isNotBlank(log.UserIdTxt__c)) {
                acc.uniqueUsers.get(entId).add(log.UserIdTxt__c);
            }
        }
    }

    /**
     * @description Rows the aggregation query may safely consume: the remaining
     *              transaction budget minus the reserve for downstream trigger SOQL.
     *              Floors at zero so a nearly-exhausted transaction skips aggregation
     *              instead of throwing.
     * @param limitRows Transaction query-row limit (Limits.getLimitQueryRows()).
     * @param usedRows  Query rows already consumed (Limits.getQueryRows()).
     * @return Number of rows the aggregation query may retrieve.
     */
    @TestVisible
    private static Integer computeRowBudget(Integer limitRows, Integer usedRows) {
        return Math.max(0, limitRows - usedRows - QUERY_ROW_RESERVE);
    }

    private static void incrementBucket(Map<Id, Map<String, Integer>> buckets, Id entId, String key) {
        if (!buckets.containsKey(entId)) {
            buckets.put(entId, new Map<String, Integer>());
        }
        Map<String, Integer> bucket = buckets.get(entId);
        bucket.put(key, (bucket.containsKey(key) ? bucket.get(key) : 0) + 1);
    }

    private static void buildSummariesAndSync(MetricsAccumulator acc) {
        List<NetworkEntity__c> toUpdate = new List<NetworkEntity__c>();
        List<SyncItem__c> syncItems = new List<SyncItem__c>();

        for (Id entId : acc.totals.keySet()) {
            Map<String, Object> summary = new Map<String, Object>();
            summary.put('lastUpdated', DateTime.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\''));
            summary.put('periodDays', AGGREGATION_DAYS);
            summary.put('totalActions', acc.totals.get(entId));
            summary.put('uniqueUsers', acc.uniqueUsers.containsKey(entId)
                ? acc.uniqueUsers.get(entId).size() : 0);
            summary.put('topActions', sortedEntries(acc.actionCounts.get(entId)));
            summary.put('topComponents', sortedEntries(acc.componentCounts.get(entId)));

            String jsonBlob = JSON.serialize(summary);

            toUpdate.add(new NetworkEntity__c(
                Id = entId,
                UsageAnalyticsJsonTxt__c = jsonBlob
            ));

            syncItems.add(new SyncItem__c(
                ObjectTypePk__c = 'UsageAnalytics',
                DirectionPk__c = 'Outbound',
                StatusPk__c = 'Queued',
                LocalRecordIdTxt__c = entId,
                PayloadTxt__c = jsonBlob
            ));
        }

        if (!toUpdate.isEmpty()) {
            update toUpdate;
        }
        // The summary stays here while sync is off.
        if (!syncItems.isEmpty() && !DeliverySyncEngine.isOff()) {
            insert syncItems;
        }
    }

    private static List<Map<String, Object>> sortedEntries(Map<String, Integer> counts) {
        if (counts == null || counts.isEmpty()) {
            return new List<Map<String, Object>>();
        }

        List<Map<String, Object>> entries = new List<Map<String, Object>>();
        for (String key : counts.keySet()) {
            entries.add(new Map<String, Object>{
                'name' => key,
                'count' => counts.get(key)
            });
        }

        // Insertion sort descending by count (small N)
        for (Integer i = 1; i < entries.size(); i++) {
            Map<String, Object> current = entries[i];
            Integer currentCount = (Integer) current.get('count');
            Integer j = i - 1;
            while (j >= 0 && (Integer) entries[j].get('count') < currentCount) {
                entries[j + 1] = entries[j];
                j--;
            }
            entries[j + 1] = current;
        }

        // Return top 10
        Integer limit10 = Math.min(entries.size(), 10);
        List<Map<String, Object>> result = new List<Map<String, Object>>();
        for (Integer i = 0; i < limit10; i++) {
            result.add(entries[i]);
        }
        return result;
    }
}
