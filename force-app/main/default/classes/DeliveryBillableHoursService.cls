/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  The one place that decides whether logged hours go on an
 *               invoice and, if not, why. The invoice builder, automatic
 *               invoicing, the "not on this invoice" list, the owed-later total
 *               and the month-end check all ask here, so they can't disagree.
 *
 *               Hours count for the day the work was done, unless they were put
 *               off and later billed: then they count for BillInPeriodDate__c.
 *               The work date itself is never changed.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public with sharing class DeliveryBillableHoursService {

    /** Why hours are not billed. */
    public static final String NO_CLIENT = 'The item has no client';
    public static final String NOT_APPROVED = 'Not approved yet';
    public static final String NO_MARK = 'No approval mark';
    public static final String REJECTED = 'Rejected';
    public static final String BILLED_LATER = 'Billed later';
    public static final String WRITTEN_OFF = 'Written off';

    /** Put in front of the text by the first version of "defer", which used Draft rows. */
    private static final String OLD_DEFER_TAG = '[DEFERRED to ';

    /**
     * @description Whether hours need an approval mark to be billed.
     * @return true when the switch is on; off means unmarked hours are billed.
     */
    public static Boolean approvedOnly() {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        return settings != null && settings.BillApprovedOnlyDateTime__c != null;
    }

    /**
     * @description Why these hours would not go on an invoice.
     * @param wl A log read by inPeriod (or with the same fields).
     * @return The reason in plain words, or null when they are billable.
     */
    public static String reasonNotBilled(WorkLog__c wl) {
        if (wl.WrittenOffDateTime__c != null) {
            return WRITTEN_OFF;
        }
        if (wl.StatusPk__c == 'Rejected') {
            return REJECTED;
        }
        if (isOwedLater(wl)) {
            return BILLED_LATER;
        }
        if (wl.StatusPk__c == null) {
            if (approvedOnly()) {
                return NO_MARK;
            }
        } else if (wl.StatusPk__c != 'Approved') {
            return NOT_APPROVED;
        }
        return wl.WorkItemLookup__r.ClientNetworkEntityLookup__c == null ? NO_CLIENT : null;
    }

    /**
     * @description Whether hours were put off and not billed since.
     * @param wl The log.
     * @return true while they are owed later.
     */
    public static Boolean isOwedLater(WorkLog__c wl) {
        return (wl.BillLaterDateTime__c != null && wl.BillInPeriodDate__c == null)
            || wasDeferredTheOldWay(wl);
    }

    /**
     * @description Whether the first version of "defer" put these hours off: a
     *              Draft row with the date written into its text.
     * @param wl The log.
     * @return true for such a row.
     */
    public static Boolean wasDeferredTheOldWay(WorkLog__c wl) {
        return wl.StatusPk__c == 'Draft' && wl.WorkDescriptionTxt__c != null
            && wl.WorkDescriptionTxt__c.startsWith(OLD_DEFER_TAG);
    }

    /**
     * @description The day the hours count for on an invoice.
     * @param wl The log.
     * @return Bill In Period when set, else the work date.
     */
    public static Date billingDate(WorkLog__c wl) {
        return wl.BillInPeriodDate__c != null ? wl.BillInPeriodDate__c : wl.WorkDateDate__c;
    }

    /**
     * @description Every log that counts for a period, billable or not.
     * @param clientId Only this client's items, or null for all items, with or
     *        without a client.
     * @param periodStart First day.
     * @param periodEnd Last day.
     * @return Logs by work date, with the fields reasonNotBilled needs.
     */
    public static List<WorkLog__c> inPeriod(Id clientId, Date periodStart, Date periodEnd) {
        return read(clientId, periodStart, periodEnd,
            '((BillInPeriodDate__c = NULL AND WorkDateDate__c >= :periodStart AND WorkDateDate__c <= :periodEnd)'
            + ' OR (BillInPeriodDate__c >= :periodStart AND BillInPeriodDate__c <= :periodEnd))');
    }

    /**
     * @description Hours worked in a period that a person billed on another one.
     * @param clientId The client.
     * @param periodStart First day.
     * @param periodEnd Last day.
     * @return Logs by work date.
     */
    public static List<WorkLog__c> billedElsewhere(Id clientId, Date periodStart, Date periodEnd) {
        return read(clientId, periodStart, periodEnd,
            '(WorkDateDate__c >= :periodStart AND WorkDateDate__c <= :periodEnd AND WrittenOffDateTime__c = NULL'
            + ' AND (BillInPeriodDate__c < :periodStart OR BillInPeriodDate__c > :periodEnd))');
    }

    private static List<WorkLog__c> read(Id clientId, Date periodStart, Date periodEnd, String which) {
        String soql = 'SELECT Id, Name, WorkItemLookup__c, WorkItemLookup__r.Name, WorkItemLookup__r.BriefDescriptionTxt__c,'
            + ' WorkItemLookup__r.ClientNetworkEntityLookup__c, WorkItemLookup__r.ClientNetworkEntityLookup__r.Name,'
            + ' HoursLoggedNumber__c, WorkDateDate__c, WorkDescriptionTxt__c, ResourceTitleTxt__c, StatusPk__c,'
            + ' BillLaterDateTime__c, BillLaterUntilDate__c, BillLaterForTxt__c, BillInPeriodDate__c, WrittenOffDateTime__c'
            + ' FROM WorkLog__c'
            + ' WHERE ' + which
            + (clientId == null ? '' : ' AND WorkItemLookup__r.ClientNetworkEntityLookup__c = :clientId')
            + ' ORDER BY WorkDateDate__c ASC, Name ASC';
        return Database.queryWithBinds(soql, new Map<String, Object>{
            'clientId' => clientId, 'periodStart' => periodStart, 'periodEnd' => periodEnd
        }, AccessLevel.SYSTEM_MODE);
    }

    /**
     * @description The logs of a period that go on this client's invoice.
     * @param clientId The client.
     * @param periodStart First day.
     * @param periodEnd Last day.
     * @return Billable logs by work date.
     */
    public static List<WorkLog__c> billable(Id clientId, Date periodStart, Date periodEnd) {
        List<WorkLog__c> out = new List<WorkLog__c>();
        for (WorkLog__c wl : inPeriod(clientId, periodStart, periodEnd)) {
            if (reasonNotBilled(wl) == null) {
                out.add(wl);
            }
        }
        return out;
    }

    /**
     * @description Money the way an invoice shows it. format() alone drops the
     *              zero in $500.90.
     * @param amount The amount; null counts as zero.
     * @return For example $1,000.00.
     */
    public static String dollars(Decimal amount) {
        Decimal value = (amount == null ? 0 : amount).setScale(2, System.RoundingMode.HALF_UP);
        String plain = value.abs().toPlainString();
        return (value < 0 ? '-$' : '$') + Long.valueOf(plain.substringBefore('.')).format() + '.' + plain.substringAfter('.');
    }

    /**
     * @description The hourly rate an invoice uses for each item: the request's
     *              (newest wins), else the item's, else the client's.
     * @param itemIds The work items.
     * @return Rate by item id; items with no rate anywhere are absent.
     */
    public static Map<Id, Decimal> ratesByItem(Set<Id> itemIds) {
        Map<Id, Decimal> rates = new Map<Id, Decimal>();
        for (WorkItem__c wi : [
            SELECT Id, BillableRateCurrency__c, ClientNetworkEntityLookup__r.DefaultHourlyRateCurrency__c
            FROM WorkItem__c WHERE Id IN :itemIds WITH SYSTEM_MODE
        ]) {
            Decimal rate = wi.BillableRateCurrency__c != null
                ? wi.BillableRateCurrency__c : wi.ClientNetworkEntityLookup__r.DefaultHourlyRateCurrency__c;
            if (rate != null) {
                rates.put(wi.Id, rate);
            }
        }
        for (WorkRequest__c req : [
            SELECT WorkItemId__c, HourlyRateCurrency__c FROM WorkRequest__c
            WHERE WorkItemId__c IN :itemIds AND StatusPk__c != 'Inactive' AND HourlyRateCurrency__c != NULL
            WITH SYSTEM_MODE
            ORDER BY CreatedDate ASC
        ]) {
            rates.put(req.WorkItemId__c, req.HourlyRateCurrency__c);
        }
        return rates;
    }
}
