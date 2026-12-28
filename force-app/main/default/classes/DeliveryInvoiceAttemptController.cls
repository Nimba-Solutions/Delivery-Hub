/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  The automatic invoices that were not made, with the reason and
 *               a way to try again. Admins only.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.ApexSharingViolations')
public without sharing class DeliveryInvoiceAttemptController {

    /** @description One automatic invoice that needs a look. */
    public class Problem {
        @AuraEnabled public Id attemptId;
        @AuraEnabled public String clientName;
        @AuraEnabled public Date periodStart;
        @AuraEnabled public Date periodEnd;
        @AuraEnabled public String reason;
        @AuraEnabled public Datetime lastTried;
    }

    /**
     * @description Automatic invoices that were not made.
     * @return Oldest first; empty when all is well.
     */
    @AuraEnabled(cacheable=true)
    public static List<Problem> getProblems() {
        requireAdmin();
        List<Problem> out = new List<Problem>();
        for (InvoiceAttempt__c a : [
            SELECT Id, ClientLookup__r.Name, PeriodStartDate__c, PeriodEndDate__c, ProblemTxt__c, LastTriedDateTime__c
            FROM InvoiceAttempt__c WHERE SolvedDateTime__c = NULL WITH SYSTEM_MODE
            ORDER BY PeriodStartDate__c, CreatedDate LIMIT 200
        ]) {
            Problem p = new Problem();
            p.attemptId = a.Id;
            p.clientName = a.ClientLookup__r.Name;
            p.periodStart = a.PeriodStartDate__c;
            p.periodEnd = a.PeriodEndDate__c;
            p.reason = a.ProblemTxt__c;
            p.lastTried = a.LastTriedDateTime__c;
            out.add(p);
        }
        return out;
    }

    /**
     * @description Tries one invoice again now.
     * @param attemptId The attempt.
     * @return Why there is still no invoice, or null when it is solved.
     */
    @AuraEnabled
    public static String tryAgain(Id attemptId) {
        requireAdmin();
        return DeliveryInvoiceAttemptService.tryOne(attemptId);
    }

    private static void requireAdmin() {
        if (!DeliveryAccessService.isAdmin()) {
            AuraHandledException e = new AuraHandledException('Only a Delivery Hub admin can see automatic invoices.');
            e.setMessage('Only a Delivery Hub admin can see automatic invoices.');
            throw e;
        }
    }
}
