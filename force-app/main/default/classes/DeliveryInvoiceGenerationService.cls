/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Service that automatically generates invoices and daily hour summaries
 *               for billing-enabled NetworkEntity__c records, for the last period
 *               that ended in each one's BillingFrequencyPk__c. Making each one,
 *               and remembering what failed, is DeliveryInvoiceAttemptService.
 *               Also marks overdue invoices past their due date.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexDoc, PMD.ExcessivePublicCount, PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public with sharing class DeliveryInvoiceGenerationService {

    /**
     * @description Main entry point called by the Queueable. Works out which
     *              invoices are due, adds the ones that failed before, and tries
     *              each in its own transaction, so one failure can't stop or
     *              undo another.
     */
    public static void generateScheduledDocuments() {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        if (!shouldRunToday(settings)) {
            return;
        }
        DeliveryInvoiceAttemptService.plan(due(settings));

        // Stamped so the next scheduler tick doesn't start a second run. What
        // fails stays open as an InvoiceAttempt__c and is tried again tomorrow.
        settings.LastInvoiceGenerationDate__c = Date.today();
        upsert settings;

        if (DeliveryInvoiceAttemptService.countOpen() > 0) {
            Database.executeBatch(new DeliveryInvoiceAttemptBatch(), 1);
        }
    }

    /**
     * @description Every automatic invoice whose period has ended. A run that was
     *              missed is caught up on the next one, but turning the feature
     *              on never reaches back to periods that ended before that.
     * @param settings The org defaults, with the date the feature was turned on.
     * @return Unsaved attempts, one per client and period.
     */
    @TestVisible
    private static List<InvoiceAttempt__c> due(DeliveryHubSettings__c settings) {
        List<InvoiceAttempt__c> out = new List<InvoiceAttempt__c>();
        for (NetworkEntity__c entity : [
            SELECT Id, BillingFrequencyPk__c, EnableBillingDateTime__c
            FROM NetworkEntity__c
            WHERE EnableBillingDateTime__c != null
            AND StatusPk__c = 'Active'
            WITH SYSTEM_MODE
        ]) {
            String frequency = String.isNotBlank(entity.BillingFrequencyPk__c) ? entity.BillingFrequencyPk__c : 'Monthly';
            Map<String, Date> period = lastPeriod(frequency, Date.today());
            if (period.isEmpty() || period.get('periodEnd') < settings.EnableInvoiceGenerationDateTime__c.date().addDays(-1)
                || period.get('periodEnd') < entity.EnableBillingDateTime__c.date().addDays(-1)) {
                continue;
            }
            out.add(new InvoiceAttempt__c(
                ClientLookup__c = entity.Id,
                TemplateTxt__c = frequency == 'Daily' ? 'Daily_Hours_Summary' : 'Invoice',
                PeriodStartDate__c = period.get('periodStart'),
                PeriodEndDate__c = period.get('periodEnd')
            ));
        }
        return out;
    }

    /**
     * @description Determines whether the invoice generation job should run today.
     * @param settings The org-level DeliveryHubSettings__c record.
     * @return true if the feature is enabled and has not already run today.
     */
    public static Boolean shouldRunToday(DeliveryHubSettings__c settings) {
        return settings != null
            && settings.EnableInvoiceGenerationDateTime__c != null
            && settings.LastInvoiceGenerationDate__c != Date.today();
    }

    /**
     * @description The last period that has ended for a billing frequency.
     * @param frequency The BillingFrequencyPk__c value.
     * @param today The day to look back from.
     * @return Map with 'periodStart' and 'periodEnd'; empty for On_Demand.
     */
    @TestVisible
    private static Map<String, Date> lastPeriod(String frequency, Date today) {
        Date nextStart;
        Date start;
        if (frequency == 'Daily') {
            nextStart = today;
            start = today.addDays(-1);
        } else if (frequency == 'Weekly') {
            nextStart = today.toStartOfWeek();
            start = nextStart.addDays(-7);
        } else if (frequency == 'Monthly') {
            nextStart = today.toStartOfMonth();
            start = nextStart.addMonths(-1);
        } else if (frequency == 'Quarterly') {
            nextStart = Date.newInstance(today.year(), 3 * ((today.month() - 1) / 3) + 1, 1);
            start = nextStart.addMonths(-3);
        } else {
            return new Map<String, Date>();
        }
        return new Map<String, Date>{ 'periodStart' => start, 'periodEnd' => nextStart.addDays(-1) };
    }

    /**
     * @description Marks invoices as overdue when they are past their due date
     *              and still in a Sent or Viewed status.
     */
    public static void markOverdueInvoices() {
        List<DeliveryDocument__c> overdue = [
            SELECT Id, StatusPk__c
            FROM DeliveryDocument__c
            WHERE DueDateDate__c < :Date.today()
            AND StatusPk__c IN ('Sent', 'Viewed')
            AND TemplatePk__c = 'Invoice'
            WITH SYSTEM_MODE
            LIMIT 200
        ];

        if (overdue.isEmpty()) {
            return;
        }

        for (DeliveryDocument__c doc : overdue) {
            doc.StatusPk__c = 'Overdue';
        }
        Database.update(overdue, AccessLevel.SYSTEM_MODE);
    }
}
