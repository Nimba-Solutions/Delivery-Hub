/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Hours with no approval mark, and the switch that makes only
 *               approved hours billable. Backs the "Hours with no approval
 *               mark" card on the Billing tab.
 *
 *               Hours loaded or synced before approvals existed have a blank
 *               status and are billed as if approved. Turning the switch on
 *               first would make an invoice drop to zero, so it is refused
 *               while any such hours are left.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation')
public with sharing class DeliveryHoursApprovalController {

    /** How many logs one call approves; the screen calls again until none are left. */
    @TestVisible
    private static Integer batchSize = 200;

    /** @description Unmarked hours on one item. */
    public class UnmarkedRow {
        @AuraEnabled public Id workItemId;
        @AuraEnabled public String itemLabel;
        @AuraEnabled public String clientName;
        @AuraEnabled public Integer lines;
        @AuraEnabled public Decimal hours;
        @AuraEnabled public Date firstDay;
        @AuraEnabled public Date lastDay;
    }

    /** @description Everything the card shows. */
    public class Unmarked {
        @AuraEnabled public List<UnmarkedRow> rows = new List<UnmarkedRow>();
        @AuraEnabled public Integer lines = 0;
        @AuraEnabled public Decimal hours = 0;
        /** Moment this was read. Approving takes nothing that arrived later. */
        @AuraEnabled public Datetime asOf;
        @AuraEnabled public Boolean approvedOnly;
    }

    /** @description What one approve call did. */
    public class ApproveResult {
        @AuraEnabled public Integer lines = 0;
        @AuraEnabled public Decimal hours = 0;
        /** Lines still to do from what was shown. */
        @AuraEnabled public Integer left = 0;
    }

    /**
     * @description Hours with no approval mark, by item, and the switch.
     * @return Rows, totals and whether only approved hours are billed.
     */
    @AuraEnabled(cacheable=true)
    public static Unmarked getUnmarked() {
        requireAdmin();
        Unmarked out = new Unmarked();
        out.asOf = Datetime.now();
        out.approvedOnly = DeliveryBillableHoursService.approvedOnly();
        // An item number can't be grouped on, so names are read separately.
        List<AggregateResult> found = [
            SELECT WorkItemLookup__c item, COUNT(Id) lines, SUM(HoursLoggedNumber__c) hours, MIN(WorkDateDate__c) firstDay, MAX(WorkDateDate__c) lastDay
            FROM WorkLog__c
            WHERE StatusPk__c = NULL AND WrittenOffDateTime__c = NULL
            WITH SYSTEM_MODE
            GROUP BY WorkItemLookup__c
            ORDER BY MIN(WorkDateDate__c)
            LIMIT 2000
        ];
        Set<Id> itemIds = new Set<Id>();
        for (AggregateResult ar : found) {
            itemIds.add((Id) ar.get('item'));
        }
        Map<Id, WorkItem__c> items = new Map<Id, WorkItem__c>([
            SELECT Id, Name, BriefDescriptionTxt__c, ClientNetworkEntityLookup__r.Name
            FROM WorkItem__c WHERE Id IN :itemIds WITH SYSTEM_MODE]);
        for (AggregateResult ar : found) {
            UnmarkedRow row = new UnmarkedRow();
            row.workItemId = (Id) ar.get('item');
            WorkItem__c item = items.get(row.workItemId);
            row.itemLabel = item == null ? '(no item)'
                : (String.isBlank(item.BriefDescriptionTxt__c) ? item.Name : item.BriefDescriptionTxt__c);
            row.clientName = item == null ? null : item.ClientNetworkEntityLookup__r.Name;
            row.lines = (Integer) ar.get('lines');
            row.hours = ar.get('hours') == null ? 0 : (Decimal) ar.get('hours');
            row.firstDay = (Date) ar.get('firstDay');
            row.lastDay = (Date) ar.get('lastDay');
            out.rows.add(row);
            out.lines += row.lines;
            out.hours += row.hours;
        }
        return out;
    }

    /**
     * @description Marks hours approved, with who and when. Nothing else about
     *              them changes, and they are not sent to another org again.
     * @param workItemId Only this item's hours. Null means the hours on no item.
     * @param everything true for all unmarked hours, whatever the item.
     * @param asOf When the list on screen was read; later arrivals stay.
     * @return What was approved and how much of what was shown is left.
     */
    @AuraEnabled
    public static ApproveResult approveUnmarked(Id workItemId, Boolean everything, Datetime asOf) {
        requireAdmin();
        if (asOf == null) {
            throw refusal('Refresh the list first.');
        }
        String filter = ' FROM WorkLog__c WHERE StatusPk__c = NULL AND WrittenOffDateTime__c = NULL AND CreatedDate <= :asOf'
            + (everything == true ? '' : ' AND WorkItemLookup__c = :workItemId');
        Map<String, Object> binds = new Map<String, Object>{
            'asOf' => asOf, 'workItemId' => workItemId, 'batchSize' => batchSize };
        List<WorkLog__c> logs = Database.queryWithBinds(
            'SELECT Id, HoursLoggedNumber__c, ApprovedByTxt__c' + filter + ' LIMIT :batchSize FOR UPDATE',
            binds, AccessLevel.SYSTEM_MODE);
        ApproveResult result = new ApproveResult();
        for (WorkLog__c wl : logs) {
            wl.StatusPk__c = 'Approved';
            DeliveryTimeLoggerController.stampApproval(wl);
            result.lines++;
            result.hours += wl.HoursLoggedNumber__c == null ? 0 : wl.HoursLoggedNumber__c;
        }
        try {
            Database.update(logs, AccessLevel.SYSTEM_MODE);
        } catch (DmlException e) {
            throw refusal('The hours could not be approved: ' + e.getDmlMessage(0));
        }
        result.left = Database.countQueryWithBinds('SELECT COUNT()' + filter, binds, AccessLevel.SYSTEM_MODE);
        return result;
    }

    /**
     * @description Turns "bill only approved hours" on or off.
     * @param turnOn The new state. On is refused while unmarked hours exist.
     */
    @AuraEnabled
    public static void setApprovedOnly(Boolean turnOn) {
        requireAdmin();
        if (turnOn == true) {
            Unmarked waiting = getUnmarked();
            if (waiting.lines > 0) {
                throw refusal(waiting.hours.stripTrailingZeros().toPlainString() + ' hours on ' + waiting.lines
                    + (waiting.lines == 1 ? ' line have' : ' lines have')
                    + ' no approval mark. Approve them first, or they would drop off the next invoice.');
            }
        }
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        settings.BillApprovedOnlyDateTime__c = turnOn == true ? Datetime.now() : null;
        upsert settings;
    }

    private static void requireAdmin() {
        if (!DeliveryAccessService.isAdmin()) {
            throw refusal('Only a Delivery Hub admin can approve these hours or change what is billed.');
        }
    }

    private static AuraHandledException refusal(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
