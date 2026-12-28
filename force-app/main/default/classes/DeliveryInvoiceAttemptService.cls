/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Makes automatic invoices and remembers the ones that failed.
 *
 *               Each invoice that is due becomes one InvoiceAttempt__c with its
 *               exact client and period. It stays open, with a plain reason,
 *               until an invoice exists or there is nothing to bill. The row is
 *               marked "not finished" before the work starts, so even a failure
 *               the platform won't let code catch leaves a trace.
 *
 *               Without sharing: rows belong to whoever runs the scheduler, and
 *               another admin must see them too. Callers check for an admin.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.ApexSharingViolations, PMD.AvoidCatchingGenericException, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public without sharing class DeliveryInvoiceAttemptService {

    public static final String NOT_FINISHED = 'It started and did not finish. The invoice may be too big to make in one go.';
    private static final Integer TEXT_MAX = 255;

    /** Lets a test make the invoice fail after it has already set the old one aside. */
    @TestVisible
    private static Boolean failAfterMaking = false;

    /**
     * @description Saves what is due and gets every open attempt ready to try.
     * @param due Unsaved attempts; ones already known are left as they are.
     */
    public static void plan(List<InvoiceAttempt__c> due) {
        for (InvoiceAttempt__c a : due) {
            a.AttemptKeyTxt__c = a.ClientLookup__c + '|' + a.TemplateTxt__c + '|' + a.PeriodStartDate__c + '|' + a.PeriodEndDate__c;
        }
        Set<String> known = new Set<String>();
        for (InvoiceAttempt__c a : due) {
            known.add(a.AttemptKeyTxt__c);
        }
        Set<String> existing = new Set<String>();
        for (InvoiceAttempt__c a : [SELECT AttemptKeyTxt__c FROM InvoiceAttempt__c WHERE AttemptKeyTxt__c IN :known WITH SYSTEM_MODE]) {
            existing.add(a.AttemptKeyTxt__c);
        }
        List<InvoiceAttempt__c> fresh = new List<InvoiceAttempt__c>();
        for (InvoiceAttempt__c a : due) {
            if (existing.add(a.AttemptKeyTxt__c)) {
                fresh.add(a);
            }
        }
        Database.insert(fresh, AccessLevel.SYSTEM_MODE);
        List<InvoiceAttempt__c> open = [SELECT Id FROM InvoiceAttempt__c WHERE SolvedDateTime__c = NULL WITH SYSTEM_MODE LIMIT 2000];
        for (InvoiceAttempt__c a : open) {
            markStarted(a);
        }
        Database.update(open, AccessLevel.SYSTEM_MODE);
    }

    /**
     * @description How many attempts still need an invoice.
     * @return Open attempts.
     */
    public static Integer countOpen() {
        return [SELECT COUNT() FROM InvoiceAttempt__c WHERE SolvedDateTime__c = NULL WITH SYSTEM_MODE];
    }

    /**
     * @description Tries one invoice. Never throws for a failed invoice: the
     *              reason goes on the attempt and everything it touched is put back.
     * @param attemptId The attempt.
     * @return The problem in plain words, or null when it is solved.
     */
    public static String tryOne(Id attemptId) {
        List<InvoiceAttempt__c> found = [
            SELECT Id, ClientLookup__c, TemplateTxt__c, PeriodStartDate__c, PeriodEndDate__c, SolvedDateTime__c,
                   ClientLookup__r.StatusPk__c, ClientLookup__r.EnableBillingDateTime__c
            FROM InvoiceAttempt__c WHERE Id = :attemptId WITH SYSTEM_MODE FOR UPDATE
        ];
        if (found.isEmpty() || found[0].SolvedDateTime__c != null) {
            return null;
        }
        InvoiceAttempt__c a = found[0];
        String problem = null;
        Savepoint before = Database.setSavepoint();
        try {
            problem = make(a);
        } catch (Exception e) {
            // The old invoice is set aside before the new one is saved; put it back.
            Database.rollback(before);
            problem = 'Salesforce said: ' + e.getMessage();
        }
        InvoiceAttempt__c result = new InvoiceAttempt__c(
            Id = a.Id, LastTriedDateTime__c = Datetime.now(),
            ProblemTxt__c = problem == null ? null : problem.left(TEXT_MAX),
            SolvedDateTime__c = problem == null ? Datetime.now() : null
        );
        Database.update(result, AccessLevel.SYSTEM_MODE);
        return problem;
    }

    // Null when an invoice exists or none is needed; else why there is none.
    private static String make(InvoiceAttempt__c a) {
        if (a.ClientLookup__c == null || a.ClientLookup__r.StatusPk__c != 'Active'
            || a.ClientLookup__r.EnableBillingDateTime__c == null || invoiceExists(a)) {
            return null;
        }
        Decimal waiting = 0;
        Boolean hasBillable = false;
        List<DeliveryDocument__c> partly = invoicesForPartOf(a);
        Boolean isAllBilled = !partly.isEmpty();
        for (WorkLog__c wl : DeliveryBillableHoursService.inPeriod(a.ClientLookup__c, a.PeriodStartDate__c, a.PeriodEndDate__c)) {
            String off = DeliveryBillableHoursService.reasonNotBilled(wl);
            if (off == null) {
                hasBillable = true;
                isAllBilled = isAllBilled && isOnOne(wl.Id, partly);
            } else if (off == DeliveryBillableHoursService.NOT_APPROVED || off == DeliveryBillableHoursService.NO_MARK) {
                waiting += wl.HoursLoggedNumber__c == null ? 0 : wl.HoursLoggedNumber__c;
            }
        }
        if (!hasBillable) {
            return waiting == 0 ? null
                : waiting.stripTrailingZeros().toPlainString() + (waiting == 1 ? ' hour is' : ' hours are') + ' waiting for approval, and there is nothing else to bill.';
        }
        if (isAllBilled) {
            return null;
        }
        if (!partly.isEmpty()) {
            return partly[0].Name + ' already bills part of these days. Make the invoice for the rest yourself, so nothing is billed twice.';
        }
        DeliveryDocGenerationService.generateDocument(
            a.ClientLookup__c, a.TemplateTxt__c, a.PeriodStartDate__c, a.PeriodEndDate__c, null);
        if (failAfterMaking) {
            throw new DmlException('Test failure');
        }
        return null;
    }

    // Invoices a person made over some of the same days.
    private static List<DeliveryDocument__c> invoicesForPartOf(InvoiceAttempt__c a) {
        return [
            SELECT Name, SnapshotTxt__c FROM DeliveryDocument__c
            WHERE NetworkEntityId__c = :a.ClientLookup__c AND TemplatePk__c = :a.TemplateTxt__c
              AND PeriodStartDate__c <= :a.PeriodEndDate__c AND PeriodEndDate__c >= :a.PeriodStartDate__c
              AND StatusPk__c != 'Superseded'
            WITH SYSTEM_MODE ORDER BY CreatedDate
        ];
    }

    private static Boolean isOnOne(Id logId, List<DeliveryDocument__c> invoices) {
        for (DeliveryDocument__c doc : invoices) {
            if (doc.SnapshotTxt__c != null && doc.SnapshotTxt__c.contains(logId)) {
                return true;
            }
        }
        return false;
    }

    // An invoice a person already made for the period stands; automatic invoicing never replaces it.
    private static Boolean invoiceExists(InvoiceAttempt__c a) {
        return [
            SELECT COUNT() FROM DeliveryDocument__c
            WHERE NetworkEntityId__c = :a.ClientLookup__c AND TemplatePk__c = :a.TemplateTxt__c
              AND PeriodStartDate__c = :a.PeriodStartDate__c AND PeriodEndDate__c = :a.PeriodEndDate__c
              AND StatusPk__c != 'Superseded'
            WITH SYSTEM_MODE
        ] > 0;
    }

    /**
     * @description Marks an attempt as begun, before the work starts.
     * @param a The attempt (not saved here).
     */
    public static void markStarted(InvoiceAttempt__c a) {
        a.LastTriedDateTime__c = Datetime.now();
        a.ProblemTxt__c = NOT_FINISHED;
    }
}
