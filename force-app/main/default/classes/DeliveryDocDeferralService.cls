/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Backs deliveryInvoicePreviewDeferPanel, an optional panel an
 *               org can place on a page. Hours put off here are the same hours
 *               the "Owed later" card totals (DeliveryOwedLaterController).
 *
 *               Until 0.303 "defer" turned a log into a Draft with the date
 *               written into its text. That let a normal approval bill it by
 *               accident and lost the real work date. New deferrals use fields;
 *               the tag helpers stay so old rows can still be read and billed.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public with sharing class DeliveryDocDeferralService {

    /**
     * @description Wire-backing query used by deliveryInvoicePreviewDeferPanel.
     *              Returns every Approved WorkLog belonging to work items whose
     *              ClientNetworkEntityLookup__c matches the supplied entity and
     *              whose WorkDateDate__c falls inside the inclusive period.
     *              Used to populate the deferral table; cacheable.
     * @param networkEntityId The client NetworkEntity__c.
     * @param periodStart     Inclusive period start (YYYY-MM-DD string or Date).
     * @param periodEnd       Inclusive period end.
     * @return The matching WorkLogs ordered by WorkDateDate__c.
     */
    @AuraEnabled(cacheable=true)
    public static List<WorkLog__c> getWorkLogsForEntityPeriod(
        Id networkEntityId, Date periodStart, Date periodEnd
    ) {
        DeliveryAccessService.requireAdmin('see hours that can be put off');
        if (networkEntityId == null || periodStart == null || periodEnd == null) {
            return new List<WorkLog__c>();
        }
        return DeliveryBillableHoursService.billable(networkEntityId, periodStart, periodEnd);
    }

    @TestVisible
    private static final String TAG_PREFIX_OPEN  = '[DEFERRED to ';
    @TestVisible
    private static final String TAG_SUFFIX_CLOSE = ']';

    /**
     * @description Flips the given WorkLog__c records from Approved to Draft and
     *              prepends a [DEFERRED to YYYY-MM-DD] tag to WorkDescriptionTxt__c
     *              capturing the milestone (acceptance) date. The original
     *              description is preserved after the tag, so a subsequent release
     *              can recover it. Logs an ActivityLog__c entry per call carrying
     *              the human-readable reason.
     * @param workLogIds   The WorkLog__c records to defer (must be non-empty).
     * @param milestoneDate The future date the deferred hours should bill on.
     * @param reason       Human-readable rationale stored in the ActivityLog note.
     * @return Count of WorkLog__c records updated.
     */
    @AuraEnabled
    public static Integer deferWorkLogs(List<Id> workLogIds, Date milestoneDate, String reason) {
        DeliveryAccessService.requireAdmin('put hours off');
        if (workLogIds == null || workLogIds.isEmpty()) {
            throw new AuraHandledException('At least one Work Log must be selected.');
        }
        if (milestoneDate == null) {
            throw new AuraHandledException('A milestone date is required.');
        }

        DeliveryOwedLaterController.putOff(workLogIds, null, milestoneDate);
        logActivity('defer', workLogIds.size(), milestoneDate, reason);
        return workLogIds.size();
    }

    /**
     * @description Releases previously-deferred WorkLogs back to Approved status
     *              when their tagged milestone date falls inside the supplied
     *              invoice period. Also shifts WorkDateDate__c to the milestone
     *              date so the released hours roll into the period's invoice.
     *              Strips the [DEFERRED to YYYY-MM-DD] tag, restoring the
     *              original description.
     * @param networkEntityId The client NetworkEntity__c being invoiced.
     * @param periodStart     Inclusive period start.
     * @param periodEnd       Inclusive period end.
     * @return Count of WorkLog__c records released.
     */
    @AuraEnabled
    public static Integer releaseDeferredForPeriod(Id networkEntityId, Date periodStart, Date periodEnd) {
        DeliveryAccessService.requireAdmin('bill hours that were put off');
        if (networkEntityId == null || periodStart == null || periodEnd == null) {
            throw new AuraHandledException('Network Entity Id and a period range are required.');
        }

        String tagSearch = TAG_PREFIX_OPEN + '%';
        List<Id> due = new List<Id>();
        for (WorkLog__c wl : [
            SELECT Id, WorkDescriptionTxt__c, BillLaterUntilDate__c
            FROM WorkLog__c
            WHERE WorkItemLookup__r.ClientNetworkEntityLookup__c = :networkEntityId
            AND WrittenOffDateTime__c = NULL
            AND BillInPeriodDate__c = NULL
            AND (BillLaterUntilDate__c != NULL OR (StatusPk__c = 'Draft' AND WorkDescriptionTxt__c LIKE :tagSearch))
            WITH SYSTEM_MODE
        ]) {
            Date milestone = wl.BillLaterUntilDate__c != null
                ? wl.BillLaterUntilDate__c : parseTaggedDate(wl.WorkDescriptionTxt__c);
            if (milestone != null && milestone >= periodStart && milestone <= periodEnd) {
                due.add(wl.Id);
            }
        }
        if (due.isEmpty()) {
            return 0;
        }
        DeliveryOwedLaterController.billOn(due, periodEnd);
        logActivity('release', due.size(), periodStart, 'Released for period '
            + String.valueOf(periodStart) + ' .. ' + String.valueOf(periodEnd));
        return due.size();
    }

    // ── Tag helpers ─────────────────────────────────────────────────────

    /**
     * @description Removes a leading [DEFERRED to YYYY-MM-DD] tag (and the single
     *              following space) from the description. Returns the input
     *              unchanged when no tag is present.
     * @param current The existing WorkDescriptionTxt__c value.
     * @return The description with the tag removed.
     */
    public static String stripTag(String current) {
        if (String.isBlank(current)) {
            return '';
        }
        if (!current.startsWith(TAG_PREFIX_OPEN)) {
            return current;
        }
        Integer closeIdx = current.indexOf(TAG_SUFFIX_CLOSE);
        if (closeIdx < 0) {
            return current;
        }
        Integer cut = closeIdx + 1;
        if (cut < current.length() && current.substring(cut, cut + 1) == ' ') {
            cut += 1;
        }
        return current.substring(cut);
    }

    /**
     * @description Parses the milestone date from a tagged description. Returns
     *              null when the tag is missing or malformed.
     * @param current The description value.
     * @return The Date encoded in the tag, or null.
     */
    public static Date parseTaggedDate(String current) {
        if (String.isBlank(current) || !current.startsWith(TAG_PREFIX_OPEN)) {
            return null;
        }
        Integer closeIdx = current.indexOf(TAG_SUFFIX_CLOSE);
        if (closeIdx < 0) {
            return null;
        }
        String iso = current.substring(TAG_PREFIX_OPEN.length(), closeIdx);
        try {
            return Date.valueOf(iso);
        } catch (Exception ex) {
            System.debug(LoggingLevel.FINE, 'parseMilestoneTag: invalid ISO date ' + iso + ' — ' + ex.getMessage());
            return null;
        }
    }

    /**
     * @description Records an activity log entry capturing the deferral / release
     *              event for downstream audit. Failures are swallowed: the
     *              business operation must succeed even if telemetry insert
     *              cannot.
     * @param action       'defer' or 'release'.
     * @param recordCount  Number of WorkLogs affected.
     * @param targetDate   Milestone date or period start.
     * @param reason       Human-readable reason text.
     */
    private static void logActivity(String action, Integer recordCount, Date targetDate, String reason) {
        Map<String, Object> ctx = new Map<String, Object>{
            'action'       => action,
            'recordCount'  => recordCount,
            'targetDate'   => String.valueOf(targetDate)
        };
        if (String.isNotBlank(reason)) {
            ctx.put('reason', reason.left(500));
        }
        try {
            ActivityLog__c log = new ActivityLog__c(
                ActionTypePk__c   = 'WorkLog_Deferral',
                ContextDataTxt__c = JSON.serialize(ctx)
            );
            Database.insert(log, AccessLevel.SYSTEM_MODE);
        } catch (Exception ex) {
            // Telemetry must not break the user's deferral action.
            System.debug(LoggingLevel.FINE, 'logActivity swallowed: ' + ex.getMessage());
        }
    }
}
