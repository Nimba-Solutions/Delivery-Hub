/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Two questions for the person running the work. On an invoice:
 *               which hours of this period are not on it, and why? At month
 *               end: do approved hours and invoices match, yes or no? Changes
 *               nothing, and answers admins only.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity, PMD.CognitiveComplexity, PMD.ExcessiveParameterList')
public with sharing class DeliveryInvoiceCheckController {

    /** Hours that still need a decision, so the month can't be closed yet. */
    private static final Set<String> UNDECIDED = new Set<String>{
        DeliveryBillableHoursService.NOT_APPROVED, DeliveryBillableHoursService.NO_MARK };

    /** @description Hours of the period that an invoice does not have. */
    public class LeftOff {
        /** false when this is not an invoice, or it has no readable copy of its lines. */
        @AuraEnabled public Boolean canCheck = false;
        @AuraEnabled public Decimal hours = 0;
        @AuraEnabled public List<DeliveryInvoiceCheckService.Row> rows = new List<DeliveryInvoiceCheckService.Row>();
        /** On the invoice, but easy to miss: billed at $0, or in the total without a line. */
        @AuraEnabled public List<DeliveryInvoiceCheckService.Row> notes = new List<DeliveryInvoiceCheckService.Row>();
    }

    /** @description One client's month. */
    public class ClientMonth {
        @AuraEnabled public Id clientId;
        @AuraEnabled public String clientName;
        @AuraEnabled public Boolean isMatch = true;
        @AuraEnabled public Decimal approvedHours = 0;
        @AuraEnabled public Decimal invoicedHours = 0;
        @AuraEnabled public List<String> invoices = new List<String>();
        /** Why it is a no. */
        @AuraEnabled public List<DeliveryInvoiceCheckService.Row> reasons = new List<DeliveryInvoiceCheckService.Row>();
        /** Left off on purpose (billed later, rejected, written off): worth knowing, not a mismatch. */
        @AuraEnabled public List<DeliveryInvoiceCheckService.Row> notes = new List<DeliveryInvoiceCheckService.Row>();
    }

    /** @description The month-end screen. */
    public class MonthCheck {
        @AuraEnabled public List<ClientMonth> clients = new List<ClientMonth>();
        @AuraEnabled public Integer matching = 0;
        @AuraEnabled public Integer notMatching = 0;
        /** Hours on items with no client: no invoice can pick these up. */
        @AuraEnabled public List<DeliveryInvoiceCheckService.Row> noClient = new List<DeliveryInvoiceCheckService.Row>();
        @AuraEnabled public Decimal noClientHours = 0;
    }

    /**
     * @description Hours that count for an invoice's period and are not on it.
     *              Items with no client are listed on every client's invoice,
     *              because nobody knows whose they are.
     * @param documentId The invoice.
     * @return Rows with reasons; empty rows mean nothing was left off.
     */
    @AuraEnabled
    public static LeftOff getLeftOff(Id documentId) {
        requireAdmin();
        LeftOff out = new LeftOff();
        List<DeliveryDocument__c> docs = [
            SELECT Id, Name, StatusPk__c, TemplatePk__c, NetworkEntityId__c, PeriodStartDate__c, PeriodEndDate__c,
                   TotalCurrency__c, SnapshotTxt__c
            FROM DeliveryDocument__c WHERE Id = :documentId WITH SYSTEM_MODE
        ];
        if (docs.isEmpty() || docs[0].TemplatePk__c != 'Invoice' || docs[0].PeriodStartDate__c == null
            || docs[0].PeriodEndDate__c == null) {
            return out;
        }
        DeliveryDocument__c doc = docs[0];
        DeliveryInvoiceCheckService.Frozen invoice = DeliveryInvoiceCheckService.thaw(doc);
        if (!invoice.isReadable) {
            return out;
        }
        out.canCheck = true;
        DeliveryInvoiceCheckService.Rows off = new DeliveryInvoiceCheckService.Rows();
        for (WorkLog__c wl : DeliveryBillableHoursService.inPeriod(null, doc.PeriodStartDate__c, doc.PeriodEndDate__c)) {
            Id clientId = wl.WorkItemLookup__r.ClientNetworkEntityLookup__c;
            if ((clientId != null && clientId != doc.NetworkEntityId__c) || invoice.hoursByLog.containsKey(wl.Id)) {
                continue;
            }
            String reason = DeliveryInvoiceCheckService.whyOff(wl);
            if (reason == null) {
                reason = DeliveryInvoiceCheckService.ADDED_AFTER;
            }
            off.add(wl, wl.WorkItemLookup__c, DeliveryInvoiceCheckService.labelOf(wl), wl.HoursLoggedNumber__c, reason);
        }
        for (WorkLog__c wl : DeliveryBillableHoursService.billedElsewhere(
            doc.NetworkEntityId__c, doc.PeriodStartDate__c, doc.PeriodEndDate__c)) {
            if (!invoice.hoursByLog.containsKey(wl.Id)) {
                off.add(wl, wl.WorkItemLookup__c, DeliveryInvoiceCheckService.labelOf(wl), wl.HoursLoggedNumber__c,
                    DeliveryInvoiceCheckService.MOVED_TO + ((Datetime) wl.BillInPeriodDate__c).formatGmt('MMMM yyyy'));
            }
        }
        DeliveryInvoiceCheckService.Rows notes = new DeliveryInvoiceCheckService.Rows();
        DeliveryInvoiceCheckService.addHidden(invoice, notes);
        out.rows = off.items;
        out.hours = off.hours;
        out.notes = notes.items;
        return out;
    }

    /**
     * @description For every client with hours or an invoice in a month: do the
     *              approved hours and the invoices match, log by log?
     * @param month Any day in the month.
     * @return One entry per client, mismatches first, plus items with no client.
     */
    @AuraEnabled
    public static MonthCheck getMonth(Date month) {
        requireAdmin();
        Date first = (month == null ? Date.today() : month).toStartOfMonth();
        Date last = first.addMonths(1).addDays(-1);
        MonthCheck out = new MonthCheck();
        Map<Id, List<WorkLog__c>> logsByClient = new Map<Id, List<WorkLog__c>>();
        Map<Id, String> names = new Map<Id, String>();
        DeliveryInvoiceCheckService.Rows orphans = new DeliveryInvoiceCheckService.Rows();
        for (WorkLog__c wl : DeliveryBillableHoursService.inPeriod(null, first, last)) {
            Id clientId = wl.WorkItemLookup__r.ClientNetworkEntityLookup__c;
            if (clientId == null) {
                orphans.add(wl, wl.WorkItemLookup__c, DeliveryInvoiceCheckService.labelOf(wl), wl.HoursLoggedNumber__c,
                    DeliveryInvoiceCheckService.whyOff(wl));
                continue;
            }
            names.put(clientId, wl.WorkItemLookup__r.ClientNetworkEntityLookup__r.Name);
            if (!logsByClient.containsKey(clientId)) {
                logsByClient.put(clientId, new List<WorkLog__c>());
            }
            logsByClient.get(clientId).add(wl);
        }
        out.noClient = orphans.items;
        out.noClientHours = orphans.hours;

        Map<Id, List<DeliveryInvoiceCheckService.Frozen>> invoicesByClient =
            new Map<Id, List<DeliveryInvoiceCheckService.Frozen>>();
        // One at a time: a frozen copy can be 130,000 characters.
        for (DeliveryDocument__c doc : [
            SELECT Id, Name, StatusPk__c, NetworkEntityId__c, NetworkEntityId__r.Name, TotalCurrency__c, SnapshotTxt__c,
                   PeriodStartDate__c, PeriodEndDate__c
            FROM DeliveryDocument__c
            WHERE TemplatePk__c = 'Invoice' AND StatusPk__c != 'Superseded' AND NetworkEntityId__c != NULL
              AND PeriodStartDate__c <= :last AND PeriodEndDate__c >= :first
            WITH SYSTEM_MODE
        ]) {
            Id clientId = doc.NetworkEntityId__c;
            names.put(clientId, doc.NetworkEntityId__r.Name);
            if (!invoicesByClient.containsKey(clientId)) {
                invoicesByClient.put(clientId, new List<DeliveryInvoiceCheckService.Frozen>());
            }
            invoicesByClient.get(clientId).add(DeliveryInvoiceCheckService.thaw(doc));
        }

        Set<Id> clientIds = new Set<Id>(logsByClient.keySet());
        clientIds.addAll(invoicesByClient.keySet());
        Map<Id, WorkLog__c> elsewhere = logsNotInMonth(logsByClient, invoicesByClient);
        List<ClientMonth> matches = new List<ClientMonth>();
        for (Id clientId : clientIds) {
            ClientMonth c = compare(
                clientId,
                logsByClient.containsKey(clientId) ? logsByClient.get(clientId) : new List<WorkLog__c>(),
                invoicesByClient.containsKey(clientId)
                    ? invoicesByClient.get(clientId) : new List<DeliveryInvoiceCheckService.Frozen>(),
                elsewhere, first, last);
            c.clientId = clientId;
            c.clientName = names.get(clientId);
            if (c.isMatch) {
                matches.add(c);
            } else {
                out.clients.add(c);
            }
        }
        out.notMatching = out.clients.size();
        out.matching = matches.size();
        out.clients.addAll(matches);
        return out;
    }

    // On an invoice that reaches into the month before or after; that part is checked there.
    private static final String NEXT_DOOR = 'next door';

    private static ClientMonth compare(
        Id clientId, List<WorkLog__c> logs, List<DeliveryInvoiceCheckService.Frozen> invoices,
        Map<Id, WorkLog__c> elsewhere, Date first, Date last
    ) {
        ClientMonth c = new ClientMonth();
        DeliveryInvoiceCheckService.Rows wrong = new DeliveryInvoiceCheckService.Rows();
        DeliveryInvoiceCheckService.Rows notes = new DeliveryInvoiceCheckService.Rows();
        Map<Id, Decimal> invoiced = new Map<Id, Decimal>();
        Map<Id, Integer> timesInvoiced = new Map<Id, Integer>();
        Set<Id> inMonth = new Map<Id, WorkLog__c>(logs).keySet();
        for (DeliveryInvoiceCheckService.Frozen f : invoices) {
            c.invoices.add(f.name + ' (' + f.status + ')');
            if (!f.isReadable) {
                wrong.add(null, null, f.name, 0, 'This invoice has no readable copy of its lines');
                continue;
            }
            for (Id logId : f.hoursByLog.keySet()) {
                String moved = inMonth.contains(logId) ? null : whereItWent(elsewhere.get(logId), f, clientId, first, last);
                if (moved == NEXT_DOOR) {
                    continue;
                }
                invoiced.put(logId, f.hoursByLog.get(logId));
                timesInvoiced.put(logId, (timesInvoiced.containsKey(logId) ? timesInvoiced.get(logId) : 0) + 1);
                c.invoicedHours += f.hoursByLog.get(logId);
                if (moved != null) {
                    wrong.add(null, f.itemByLog.get(logId), f.labelByItem.get(f.itemByLog.get(logId)),
                        f.hoursByLog.get(logId), moved);
                }
            }
            DeliveryInvoiceCheckService.addHidden(f, notes);
        }
        for (WorkLog__c wl : logs) {
            String label = DeliveryInvoiceCheckService.labelOf(wl);
            String off = DeliveryInvoiceCheckService.whyOff(wl);
            Decimal hours = wl.HoursLoggedNumber__c == null ? 0 : wl.HoursLoggedNumber__c;
            Boolean onInvoice = invoiced.containsKey(wl.Id);
            if (off == null) {
                c.approvedHours += hours;
            }
            if (onInvoice && timesInvoiced.get(wl.Id) > 1) {
                wrong.add(wl, wl.WorkItemLookup__c, label, hours, DeliveryInvoiceCheckService.ON_TWO);
            }
            if (onInvoice && off != null) {
                wrong.add(wl, wl.WorkItemLookup__c, label, invoiced.get(wl.Id),
                    DeliveryInvoiceCheckService.NOT_BILLABLE_NOW + ': ' + off.uncapitalize());
            } else if (onInvoice && invoiced.get(wl.Id) != hours) {
                DeliveryInvoiceCheckService.Row r =
                    wrong.add(wl, wl.WorkItemLookup__c, label, hours, DeliveryInvoiceCheckService.CHANGED_AFTER);
                r.invoicedHours = (r.invoicedHours == null ? 0 : r.invoicedHours) + invoiced.get(wl.Id);
            } else if (!onInvoice && off == null) {
                wrong.add(wl, wl.WorkItemLookup__c, label, hours, invoices.isEmpty()
                    ? DeliveryInvoiceCheckService.NO_INVOICE : DeliveryInvoiceCheckService.ADDED_AFTER);
            } else if (!onInvoice) {
                (UNDECIDED.contains(off) ? wrong : notes).add(wl, wl.WorkItemLookup__c, label, hours, off);
            }
        }
        c.reasons = wrong.items;
        c.notes = notes.items;
        c.isMatch = wrong.items.isEmpty();
        return c;
    }

    // Logs an invoice carries that don't count for this month: moved to another day or client, or gone.
    private static Map<Id, WorkLog__c> logsNotInMonth(
        Map<Id, List<WorkLog__c>> logsByClient, Map<Id, List<DeliveryInvoiceCheckService.Frozen>> invoicesByClient
    ) {
        Set<Id> wanted = new Set<Id>();
        for (List<DeliveryInvoiceCheckService.Frozen> invoices : invoicesByClient.values()) {
            for (DeliveryInvoiceCheckService.Frozen f : invoices) {
                wanted.addAll(f.hoursByLog.keySet());
            }
        }
        // Hours of the month may sit under another client by now: keep those as read, and look up only the rest.
        Map<Id, WorkLog__c> found = new Map<Id, WorkLog__c>();
        for (List<WorkLog__c> logs : logsByClient.values()) {
            found.putAll(logs);
        }
        wanted.removeAll(found.keySet());
        found.putAll([
            SELECT Id, WorkDateDate__c, BillInPeriodDate__c, WorkItemLookup__r.ClientNetworkEntityLookup__c
            FROM WorkLog__c WHERE Id IN :wanted WITH SYSTEM_MODE
        ]);
        return found;
    }

    // Why a log on this client's invoice is not among this client's hours of the month.
    private static String whereItWent(
        WorkLog__c wl, DeliveryInvoiceCheckService.Frozen f, Id clientId, Date first, Date last
    ) {
        String lead = DeliveryInvoiceCheckService.NOT_BILLABLE_NOW;
        if (wl == null) {
            return lead + ': the hours were deleted';
        }
        if (wl.WorkItemLookup__r.ClientNetworkEntityLookup__c != clientId) {
            return lead + ': the item now has another client, or none';
        }
        Date day = DeliveryBillableHoursService.billingDate(wl);
        Boolean insideThisInvoice = f.periodStart <= day && f.periodEnd >= day;
        return insideThisInvoice && (day < first || day > last) ? NEXT_DOOR : lead + ': the hours now count for another period';
    }

    private static void requireAdmin() {
        if (!DeliveryAccessService.isAdmin()) {
            AuraHandledException e = new AuraHandledException('Only a Delivery Hub admin can check invoices against hours.');
            e.setMessage('Only a Delivery Hub admin can check invoices against hours.');
            throw e;
        }
    }
}
