/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Hours done now and billed when something happens: the total,
 *               by client and by what it waits for, with the money when a rate
 *               is known. Backs the "Owed later" card on the Billing tab.
 *
 *               Put-off hours stay off every invoice until a person bills
 *               them, even after the date they wait for. Billing them records
 *               which period they count for; the day the work was done never
 *               changes. Written-off hours keep their record and reason.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public with sharing class DeliveryOwedLaterController {

    private static final Integer MAX_LINES = 2000;
    private static final Integer TEXT_MAX = 255;

    /** @description Hours that wait for the same thing, for one client. */
    public class Pile {
        @AuraEnabled public String key;
        @AuraEnabled public String clientName;
        @AuraEnabled public String waitsFor;
        @AuraEnabled public Date waitsUntil;
        /** The date has come, so a person can bill them now. */
        @AuraEnabled public Boolean isDue = false;
        @AuraEnabled public Integer lines = 0;
        @AuraEnabled public Decimal hours = 0;
        @AuraEnabled public Decimal amount = 0;
        /** Hours in this pile with no hourly rate set, so not in the amount. */
        @AuraEnabled public Decimal hoursNoRate = 0;
        @AuraEnabled public List<String> items = new List<String>();
        @AuraEnabled public List<Id> logIds = new List<Id>();
    }

    /** @description Everything the card shows. */
    public class OwedLater {
        @AuraEnabled public List<Pile> piles = new List<Pile>();
        @AuraEnabled public Decimal hours = 0;
        @AuraEnabled public Decimal amount = 0;
        @AuraEnabled public Decimal hoursNoRate = 0;
    }

    /** @description What a change did. */
    public class Moved {
        @AuraEnabled public Decimal hours = 0;
        /** Unsent invoices that were made again, or set aside because nothing was left on them. */
        @AuraEnabled public List<String> invoices = new List<String>();
    }

    /** @description One log that can be put off. */
    public class LogRow {
        @AuraEnabled public Id logId;
        @AuraEnabled public String itemLabel;
        @AuraEnabled public Date workDate;
        @AuraEnabled public Decimal hours;
        @AuraEnabled public String description;
    }

    /**
     * @description All hours owed later.
     * @return Piles by client and what they wait for, with totals.
     */
    @AuraEnabled(cacheable=true)
    public static OwedLater getOwedLater() {
        requireAdmin();
        List<WorkLog__c> logs = new List<WorkLog__c>();
        Set<Id> itemIds = new Set<Id>();
        for (WorkLog__c wl : owedQuery(null)) {
            if (DeliveryBillableHoursService.reasonNotBilled(wl) == DeliveryBillableHoursService.BILLED_LATER) {
                logs.add(wl);
                itemIds.add(wl.WorkItemLookup__c);
            }
        }
        Map<Id, Decimal> rates = DeliveryBillableHoursService.ratesByItem(itemIds);
        OwedLater out = new OwedLater();
        Map<String, Pile> byKey = new Map<String, Pile>();
        for (WorkLog__c wl : logs) {
            Pile p = pileFor(wl, byKey, out);
            Decimal hours = wl.HoursLoggedNumber__c == null ? 0 : wl.HoursLoggedNumber__c;
            p.lines++;
            p.hours += hours;
            p.logIds.add(wl.Id);
            String label = labelOf(wl);
            if (!p.items.contains(label)) {
                p.items.add(label);
            }
            Decimal rate = rates.get(wl.WorkItemLookup__c);
            if (rate == null) {
                p.hoursNoRate += hours;
                out.hoursNoRate += hours;
            } else {
                p.amount += hours * rate;
                out.amount += hours * rate;
            }
            out.hours += hours;
        }
        return out;
    }

    /**
     * @description Hours of one client and month that would go on its invoice
     *              today, to choose from when putting hours off.
     * @param clientId The client.
     * @param monthStart Any day in the month.
     * @return Billable logs, by day. Read fresh each time, never from a cache.
     */
    @AuraEnabled
    public static List<LogRow> getBillable(Id clientId, Date monthStart) {
        requireAdmin();
        if (clientId == null || monthStart == null) {
            return new List<LogRow>();
        }
        Date first = monthStart.toStartOfMonth();
        List<LogRow> rows = new List<LogRow>();
        for (WorkLog__c wl : DeliveryBillableHoursService.billable(clientId, first, first.addMonths(1).addDays(-1))) {
            LogRow row = new LogRow();
            row.logId = wl.Id;
            row.itemLabel = labelOf(wl);
            row.workDate = wl.WorkDateDate__c;
            row.hours = wl.HoursLoggedNumber__c;
            row.description = wl.WorkDescriptionTxt__c;
            rows.add(row);
        }
        return rows;
    }

    /**
     * @description Puts hours off. They leave the next invoice and join the
     *              owed-later total.
     * @param logIds The logs.
     * @param waitsFor The event they wait for.
     * @param waitsUntil Or the date.
     * @return Hours put off, and the drafts made again without them.
     */
    @AuraEnabled
    public static Moved putOff(List<Id> logIds, String waitsFor, Date waitsUntil) {
        requireAdmin();
        if (String.isBlank(waitsFor) && waitsUntil == null) {
            throw refusal('Say what these hours are waiting for: an event or a date.');
        }
        refuseTooLong('What they are waiting for', waitsFor);
        List<WorkLog__c> logs = lockChosen(logIds);
        Moved result = new Moved();
        Map<Id, Date> dayByLog = new Map<Id, Date>();
        for (WorkLog__c wl : logs) {
            if (DeliveryBillableHoursService.reasonNotBilled(wl) != null) {
                throw refusal('Some of these hours are not billable any more. Refresh and choose again. Nothing was changed.');
            }
            dayByLog.put(wl.Id, DeliveryBillableHoursService.billingDate(wl));
            refuseSentInvoice(wl, dayByLog.get(wl.Id), 'are already on');
            result.hours += wl.HoursLoggedNumber__c == null ? 0 : wl.HoursLoggedNumber__c;
            wl.BillLaterDateTime__c = Datetime.now();
            wl.BillLaterForTxt__c = String.isBlank(waitsFor) ? null : waitsFor.trim();
            wl.BillLaterUntilDate__c = waitsUntil;
            wl.BillInPeriodDate__c = null;
        }
        save(logs);
        result.invoices = remakeDrafts(logs, dayByLog, false);
        return result;
    }

    /**
     * @description Puts owed hours on the invoice for a month.
     * @param logIds The logs.
     * @param billMonth Any day in the month whose invoice should carry them.
     * @return Hours billed, and the drafts made again with them.
     */
    @AuraEnabled
    public static Moved billNow(List<Id> logIds, Date billMonth) {
        requireAdmin();
        if (billMonth == null) {
            throw refusal('Choose the month whose invoice should carry them.');
        }
        return billOn(logIds, dayIn(billMonth));
    }

    /**
     * @description Puts owed hours on the invoice that covers a day.
     * @param logIds The logs.
     * @param billDate The day they count for.
     * @return Hours billed, and the drafts made again with them.
     */
    public static Moved billOn(List<Id> logIds, Date billDate) {
        List<WorkLog__c> logs = lockOwed(logIds);
        Moved result = new Moved();
        Map<Id, Date> dayByLog = new Map<Id, Date>();
        for (WorkLog__c wl : logs) {
            if (wl.WorkItemLookup__r.ClientNetworkEntityLookup__c == null) {
                throw refusal('"' + labelOf(wl) + '" has no client, so no invoice can carry it. Set the client first. Nothing was changed.');
            }
            refuseSentInvoice(wl, billDate, 'would miss');
            dayByLog.put(wl.Id, billDate);
            result.hours += wl.HoursLoggedNumber__c == null ? 0 : wl.HoursLoggedNumber__c;
            clearOldTag(wl);
            wl.BillInPeriodDate__c = billDate;
        }
        save(logs);
        result.invoices = remakeDrafts(logs, dayByLog, true);
        return result;
    }

    /**
     * @description Writes owed hours off for good.
     * @param logIds The logs.
     * @param reason Why. Required.
     * @return Hours written off.
     */
    @AuraEnabled
    public static Decimal writeOff(List<Id> logIds, String reason) {
        requireAdmin();
        if (String.isBlank(reason)) {
            throw refusal('Say why these hours will never be billed.');
        }
        refuseTooLong('The reason', reason);
        List<WorkLog__c> logs = lockOwed(logIds);
        Decimal hours = 0;
        for (WorkLog__c wl : logs) {
            hours += wl.HoursLoggedNumber__c == null ? 0 : wl.HoursLoggedNumber__c;
            wl.WrittenOffDateTime__c = Datetime.now();
            wl.WrittenOffReasonTxt__c = reason.trim();
        }
        save(logs);
        return hours;
    }

    // ── Internals ───────────────────────────────────────────────────────

    // chosen null = everything put off; else just these rows, locked.
    private static List<WorkLog__c> owedQuery(List<Id> chosen) {
        String soql = 'SELECT Id, WorkItemLookup__c, WorkItemLookup__r.Name, WorkItemLookup__r.BriefDescriptionTxt__c,'
            + ' WorkItemLookup__r.ClientNetworkEntityLookup__c, WorkItemLookup__r.ClientNetworkEntityLookup__r.Name,'
            + ' HoursLoggedNumber__c, WorkDateDate__c, WorkDescriptionTxt__c, StatusPk__c, ApprovedByTxt__c,'
            + ' BillLaterDateTime__c, BillLaterUntilDate__c, BillLaterForTxt__c, BillInPeriodDate__c, WrittenOffDateTime__c'
            + ' FROM WorkLog__c WHERE '
            + (chosen == null
                ? '(BillLaterDateTime__c != NULL OR (StatusPk__c = \'Draft\' AND WorkDescriptionTxt__c LIKE \'[DEFERRED to %\'))'
                    + ' AND WrittenOffDateTime__c = NULL AND BillInPeriodDate__c = NULL'
                    + ' ORDER BY WorkItemLookup__r.ClientNetworkEntityLookup__r.Name NULLS LAST, WorkDateDate__c LIMIT ' + MAX_LINES
                : 'Id IN :chosen FOR UPDATE');
        return Database.queryWithBinds(soql, new Map<String, Object>{ 'chosen' => chosen }, AccessLevel.SYSTEM_MODE);
    }

    private static List<WorkLog__c> lockChosen(List<Id> logIds) {
        if (logIds == null || logIds.isEmpty()) {
            throw refusal('Choose the hours first.');
        }
        sentInvoiceByShape.clear(); // remembered within one call only
        List<WorkLog__c> logs = owedQuery(logIds);
        if (logs.size() != new Set<Id>(logIds).size()) {
            throw refusal('Some of these hours no longer exist. Refresh and choose again. Nothing was changed.');
        }
        refuseBilledToSomeoneElse(logs);
        return logs;
    }

    // The item can change client after its hours went out. Billing them to the new one would bill them twice.
    private static void refuseBilledToSomeoneElse(List<WorkLog__c> logs) {
        Date first = DeliveryBillableHoursService.billingDate(logs[0]);
        Date last = first;
        for (WorkLog__c wl : logs) {
            Date day = DeliveryBillableHoursService.billingDate(wl);
            first = day < first ? day : first;
            last = day > last ? day : last;
        }
        for (DeliveryDocument__c doc : [
            SELECT Name, NetworkEntityId__c, SnapshotTxt__c FROM DeliveryDocument__c
            WHERE TemplatePk__c = 'Invoice' AND StatusPk__c NOT IN ('Draft', 'Ready', 'Superseded')
              AND PeriodStartDate__c <= :last AND PeriodEndDate__c >= :first
            WITH SYSTEM_MODE
        ]) {
            for (WorkLog__c wl : logs) {
                if (wl.WorkItemLookup__r.ClientNetworkEntityLookup__c != doc.NetworkEntityId__c
                    && doc.SnapshotTxt__c != null && doc.SnapshotTxt__c.contains(wl.Id)) {
                    throw refusal('Some of these hours are on invoice ' + doc.Name
                        + ', which was already sent to another client. Nothing was changed.');
                }
            }
        }
    }

    private static List<WorkLog__c> lockOwed(List<Id> logIds) {
        List<WorkLog__c> logs = lockChosen(logIds);
        for (WorkLog__c wl : logs) {
            if (DeliveryBillableHoursService.reasonNotBilled(wl) != DeliveryBillableHoursService.BILLED_LATER) {
                throw refusal('Some of these hours were already billed or written off. Refresh to see what is left. Nothing was changed.');
            }
        }
        return logs;
    }

    private static Pile pileFor(WorkLog__c wl, Map<String, Pile> byKey, OwedLater out) {
        String client = wl.WorkItemLookup__r.ClientNetworkEntityLookup__r.Name;
        Date until = wl.BillLaterUntilDate__c;
        if (until == null && DeliveryBillableHoursService.wasDeferredTheOldWay(wl)) {
            until = DeliveryDocDeferralService.parseTaggedDate(wl.WorkDescriptionTxt__c);
        }
        String key = wl.WorkItemLookup__r.ClientNetworkEntityLookup__c + '|' + until + '|'
            + (wl.BillLaterForTxt__c == null ? '' : wl.BillLaterForTxt__c.toLowerCase());
        if (!byKey.containsKey(key)) {
            Pile p = new Pile();
            p.key = key;
            p.clientName = client;
            p.waitsFor = wl.BillLaterForTxt__c;
            p.waitsUntil = until;
            p.isDue = until != null && until <= Date.today();
            byKey.put(key, p);
            out.piles.add(p);
        }
        return byKey.get(key);
    }

    // The first version of "defer" kept the date in the text and the row as Draft.
    private static void clearOldTag(WorkLog__c wl) {
        if (DeliveryBillableHoursService.wasDeferredTheOldWay(wl)) {
            wl.WorkDescriptionTxt__c = DeliveryDocDeferralService.stripTag(wl.WorkDescriptionTxt__c);
            wl.StatusPk__c = 'Approved';
            DeliveryTimeLoggerController.stampApproval(wl);
        }
    }

    // Today for this month, the last day for an earlier month, the first for a later one.
    private static Date dayIn(Date month) {
        Date first = month.toStartOfMonth();
        Date thisMonth = Date.today().toStartOfMonth();
        if (first == thisMonth) {
            return Date.today();
        }
        return first < thisMonth ? first.addMonths(1).addDays(-1) : first;
    }

    // A draft is a frozen copy. One that still has put-off hours, or lacks billed ones, would bill them twice or never.
    @SuppressWarnings('PMD.OperationWithLimitsInLoop') // a client has one or two unsent invoices for a day
    private static List<String> remakeDrafts(List<WorkLog__c> logs, Map<Id, Date> dayByLog, Boolean shouldHave) {
        List<String> said = new List<String>();
        for (DeliveryDocument__c doc : [
            SELECT Id, Name, NetworkEntityId__c, PeriodStartDate__c, PeriodEndDate__c, MetadataTxt__c, SnapshotTxt__c,
                   StatusPk__c, ScheduledSendDateTime__c, AiNarrativeTxt__c, DueDateDate__c, TermsTxt__c
            FROM DeliveryDocument__c
            WHERE NetworkEntityId__c != NULL AND TemplatePk__c = 'Invoice' AND StatusPk__c IN ('Draft', 'Ready')
              AND PeriodStartDate__c != NULL AND PeriodEndDate__c != NULL
            WITH SYSTEM_MODE ORDER BY PeriodStartDate__c
        ]) {
            Boolean isStale = false;
            for (WorkLog__c wl : logs) {
                Date day = dayByLog.get(wl.Id);
                // Every client's drafts: the item may have had another client when a draft was made.
                Boolean belongs = shouldHave && wl.WorkItemLookup__r.ClientNetworkEntityLookup__c == doc.NetworkEntityId__c
                    && day >= doc.PeriodStartDate__c && day <= doc.PeriodEndDate__c;
                isStale = isStale || (doc.SnapshotTxt__c != null && doc.SnapshotTxt__c.contains(wl.Id)) != belongs;
            }
            if (isStale) {
                said.add(remake(doc));
            }
        }
        return said;
    }

    private static String remake(DeliveryDocument__c doc) {
        if (DeliveryBillableHoursService.billable(doc.NetworkEntityId__c, doc.PeriodStartDate__c, doc.PeriodEndDate__c).isEmpty()) {
            Database.update(new DeliveryDocument__c(
                Id = doc.Id, StatusPk__c = 'Superseded', ScheduledSendDateTime__c = null, ScheduledRecipientEmailTxt__c = null), AccessLevel.SYSTEM_MODE);
            return doc.Name + ' was set aside: nothing is left on it';
        }
        Id newId = DeliveryDocGenerationService.generateDocument(
            doc.NetworkEntityId__c, 'Invoice', doc.PeriodStartDate__c, doc.PeriodEndDate__c, doc.MetadataTxt__c);
        // What a person added to the old draft stays.
        DeliveryDocument__c made = [SELECT Name, DueDateDate__c, TermsTxt__c FROM DeliveryDocument__c WHERE Id = :newId WITH SYSTEM_MODE];
        made.AiNarrativeTxt__c = doc.AiNarrativeTxt__c;
        made.DueDateDate__c = doc.DueDateDate__c == null ? made.DueDateDate__c : doc.DueDateDate__c;
        made.TermsTxt__c = String.isBlank(doc.TermsTxt__c) ? made.TermsTxt__c : doc.TermsTxt__c;
        Database.update(made, AccessLevel.SYSTEM_MODE);
        return doc.Name + ' was made again as ' + made.Name
            + (doc.ScheduledSendDateTime__c != null ? ', and its scheduled email was cancelled'
                : (doc.StatusPk__c == 'Ready' ? ', and needs your look before it is ready' : ''));
    }

    private static Map<String, String> sentInvoiceByShape = new Map<String, String>();

    // An invoice that already went out does not change, so hours moved on or off its period would be lost or billed twice.
    private static void refuseSentInvoice(WorkLog__c wl, Date day, String how) {
        Id clientId = wl.WorkItemLookup__r.ClientNetworkEntityLookup__c;
        String shape = clientId + '|' + day;
        if (!sentInvoiceByShape.containsKey(shape)) {
            List<DeliveryDocument__c> sent = [
                SELECT Name FROM DeliveryDocument__c
                WHERE NetworkEntityId__c = :clientId AND TemplatePk__c = 'Invoice'
                  AND PeriodStartDate__c <= :day AND PeriodEndDate__c >= :day
                  AND StatusPk__c NOT IN ('Draft', 'Ready', 'Superseded')
                WITH SYSTEM_MODE LIMIT 1
            ];
            sentInvoiceByShape.put(shape, sent.isEmpty() ? null : sent[0].Name);
        }
        if (sentInvoiceByShape.get(shape) != null) {
            throw refusal('These hours ' + how + ' invoice ' + sentInvoiceByShape.get(shape)
                + ', which was already sent. ' + (how == 'would miss' ? 'Choose another month. ' : '') + 'Nothing was changed.');
        }
    }

    private static String labelOf(WorkLog__c wl) {
        String title = wl.WorkItemLookup__r.BriefDescriptionTxt__c;
        return String.isBlank(title) ? wl.WorkItemLookup__r.Name : title;
    }

    private static void save(List<WorkLog__c> logs) {
        try {
            Database.update(logs, AccessLevel.SYSTEM_MODE);
        } catch (DmlException e) {
            throw refusal('Nothing was changed: ' + e.getDmlMessage(0));
        }
    }

    private static void refuseTooLong(String label, String text) {
        if (text != null && text.trim().length() > TEXT_MAX) {
            throw refusal(label + ' can hold 255 characters.');
        }
    }

    private static void requireAdmin() {
        if (!DeliveryAccessService.isAdmin()) {
            throw refusal('Only a Delivery Hub admin can see or change hours owed later.');
        }
    }

    private static AuraHandledException refusal(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
