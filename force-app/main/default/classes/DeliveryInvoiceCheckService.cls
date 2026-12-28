/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Compares invoices with the logged hours, line by line. An
 *               invoice keeps a frozen copy of the logs it was built from, so
 *               the comparison is by log and hours, not by totals: two mistakes
 *               that cancel out still show.
 *
 *               Reads only. What it finds is for the person running the work
 *               and is never stored on the document, because document data also
 *               goes out through the client's link.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity, PMD.CognitiveComplexity, PMD.ExcessiveParameterList')
public with sharing class DeliveryInvoiceCheckService {

    public static final String ADDED_AFTER = 'Added or approved after the invoice was made';
    public static final String CHANGED_AFTER = 'Changed after the invoice was made';
    public static final String NOT_BILLABLE_NOW = 'On the invoice, but not billable now';
    public static final String ON_TWO = 'On more than one invoice';
    public static final String NO_RATE = 'Billed at $0: no hourly rate is set';
    public static final String NO_LINE = 'In the total, but not listed: the item adds up to 0 hours or less';
    public static final String MOVED_TO = 'Billed on another month: ';
    public static final String NO_INVOICE = 'No invoice yet';

    /**
     * @description Hours on one item with one reason.
     */
    public class Row {
        @AuraEnabled public Id workItemId;
        @AuraEnabled public String itemLabel;
        @AuraEnabled public String clientName;
        @AuraEnabled public Decimal hours = 0;
        @AuraEnabled public Integer lines = 0;
        @AuraEnabled public String reason;
        /** Days the hours were worked, first and last. */
        @AuraEnabled public Date firstDay;
        @AuraEnabled public Date lastDay;
        /** Hours the invoice has, when the log says something else now. */
        @AuraEnabled public Decimal invoicedHours;
    }

    /**
     * @description The frozen lines of one invoice.
     */
    public class Frozen {
        public Id documentId;
        public String name;
        public String status;
        public Decimal total;
        public Date periodStart;
        public Date periodEnd;
        public Boolean isReadable = false;
        public Map<Id, Decimal> hoursByLog = new Map<Id, Decimal>();
        public Map<Id, Id> itemByLog = new Map<Id, Id>();
        public Map<Id, String> labelByItem = new Map<Id, String>();
        public Set<Id> listedItems = new Set<Id>();
        public Map<Id, Decimal> rateByItem = new Map<Id, Decimal>();
    }

    /**
     * @description Collects rows, one per item and reason.
     */
    public class Rows {
        private Map<String, Row> byKey = new Map<String, Row>();
        public List<Row> items = new List<Row>();
        public Decimal hours = 0;

        /**
         * @description Adds one log.
         * @param wl The log (may be null when it no longer exists).
         * @param itemId Its work item.
         * @param label The item's title.
         * @param hours Hours to count.
         * @param reason Why.
         * @return The row it went into.
         */
        public Row add(WorkLog__c wl, Id itemId, String label, Decimal hours, String reason) {
            String key = itemId + '|' + reason;
            if (!byKey.containsKey(key)) {
                Row r = new Row();
                r.workItemId = itemId;
                r.itemLabel = label;
                r.reason = reason;
                r.clientName = wl == null ? null : wl.WorkItemLookup__r.ClientNetworkEntityLookup__r.Name;
                byKey.put(key, r);
                items.add(r);
            }
            Row row = byKey.get(key);
            Decimal h = hours == null ? 0 : hours;
            row.hours += h;
            row.lines++;
            this.hours += h;
            if (wl != null && wl.WorkDateDate__c != null) {
                row.firstDay = row.firstDay == null || wl.WorkDateDate__c < row.firstDay ? wl.WorkDateDate__c : row.firstDay;
                row.lastDay = row.lastDay == null || wl.WorkDateDate__c > row.lastDay ? wl.WorkDateDate__c : row.lastDay;
            }
            return row;
        }
    }

    /**
     * @description Reads the frozen lines out of an invoice.
     * @param doc A document with SnapshotTxt__c, Name, StatusPk__c, TotalCurrency__c and its period.
     * @return The lines; isReadable is false when there is no usable copy.
     */
    public static Frozen thaw(DeliveryDocument__c doc) {
        Frozen f = new Frozen();
        f.documentId = doc.Id;
        f.name = doc.Name;
        f.status = doc.StatusPk__c;
        f.total = doc.TotalCurrency__c;
        f.periodStart = doc.PeriodStartDate__c;
        f.periodEnd = doc.PeriodEndDate__c;
        if (String.isBlank(doc.SnapshotTxt__c)) {
            return f;
        }
        Map<String, Object> snapshot;
        try {
            snapshot = (Map<String, Object>) JSON.deserializeUntyped(doc.SnapshotTxt__c);
        } catch (Exception e) {
            return f;
        }
        f.isReadable = true;
        Map<String, Object> entity = (Map<String, Object>) snapshot.get('entity');
        Decimal clientRate = entity == null ? null : (Decimal) entity.get('defaultRate');
        for (Object o : listIn(snapshot, 'workItems')) {
            Map<String, Object> m = (Map<String, Object>) o;
            Id itemId = (Id) m.get('id');
            f.listedItems.add(itemId);
            f.labelByItem.put(itemId, String.isBlank((String) m.get('description'))
                ? (String) m.get('name') : (String) m.get('description'));
            f.rateByItem.put(itemId, m.get('billableRate') == null ? clientRate : (Decimal) m.get('billableRate'));
        }
        for (Object o : listIn(snapshot, 'workRequests')) {
            Map<String, Object> m = (Map<String, Object>) o;
            if (m.get('hourlyRate') != null) {
                f.rateByItem.put((Id) m.get('workItemId'), (Decimal) m.get('hourlyRate'));
            }
        }
        for (Object o : listIn(snapshot, 'workLogs')) {
            Map<String, Object> m = (Map<String, Object>) o;
            Id logId = (Id) m.get('id');
            Id itemId = (Id) m.get('workItemId');
            f.hoursByLog.put(logId, m.get('hours') == null ? 0 : (Decimal) m.get('hours'));
            f.itemByLog.put(logId, itemId);
            if (!f.labelByItem.containsKey(itemId)) {
                f.labelByItem.put(itemId, (String) m.get('workItemName'));
            }
            if (!f.rateByItem.containsKey(itemId)) {
                f.rateByItem.put(itemId, clientRate);
            }
        }
        return f;
    }

    /**
     * @description What an invoice says that a reader would not see on it:
     *              hours billed at nothing, and items in the total but not listed.
     * @param f The frozen invoice.
     * @param out Rows to add to.
     */
    public static void addHidden(Frozen f, Rows out) {
        Map<Id, Decimal> hoursByItem = new Map<Id, Decimal>();
        for (Id logId : f.hoursByLog.keySet()) {
            Id itemId = f.itemByLog.get(logId);
            hoursByItem.put(itemId, (hoursByItem.containsKey(itemId) ? hoursByItem.get(itemId) : 0) + f.hoursByLog.get(logId));
        }
        for (Id itemId : hoursByItem.keySet()) {
            Decimal rate = f.rateByItem.get(itemId);
            if (!f.listedItems.contains(itemId)) {
                out.add(null, itemId, f.labelByItem.get(itemId), hoursByItem.get(itemId), NO_LINE);
            } else if (rate == null || rate == 0) {
                out.add(null, itemId, f.labelByItem.get(itemId), hoursByItem.get(itemId), NO_RATE);
            }
        }
    }

    /**
     * @description The reason a log is not on an invoice, with what it waits for.
     * @param wl The log.
     * @return Plain words; null when it is billable.
     */
    public static String whyOff(WorkLog__c wl) {
        String reason = DeliveryBillableHoursService.reasonNotBilled(wl);
        if (reason != DeliveryBillableHoursService.BILLED_LATER) {
            return reason;
        }
        String waits = String.isNotBlank(wl.BillLaterForTxt__c) ? wl.BillLaterForTxt__c
            : (wl.BillLaterUntilDate__c == null ? null : wl.BillLaterUntilDate__c.format());
        return waits == null ? reason : reason + ': ' + waits;
    }

    /**
     * @description The title people know an item by.
     * @param wl A log with its item's fields.
     * @return Title, or the item number when there is none.
     */
    public static String labelOf(WorkLog__c wl) {
        String title = wl.WorkItemLookup__r.BriefDescriptionTxt__c;
        return String.isBlank(title) ? wl.WorkItemLookup__r.Name : title;
    }

    private static List<Object> listIn(Map<String, Object> snapshot, String key) {
        List<Object> found = (List<Object>) snapshot.get(key);
        return found == null ? new List<Object>() : found;
    }
}
