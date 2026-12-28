/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Asked right before an approval is saved: would the work still
 *               be over its hours? Read fresh each time, because hours can be
 *               logged while the approver's page sits open.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation')
public with sharing class DeliveryApprovalCheckController {

    /**
     * @description One request whose approval would leave its work over.
     */
    public class ShortfallDTO {
        @AuraEnabled public Id requestId;
        @AuraEnabled public String itemLabel;
        @AuraEnabled public Boolean isExtra;
        @AuraEnabled public Decimal usedHours;
        @AuraEnabled public Decimal approvingHours;
        @AuraEnabled public Decimal overHours;
    }

    /**
     * @description Finds the requests that would stay over. Saves nothing.
     * @param requestIds The requests about to be approved.
     * @param approvedHours Hours to approve instead of the quoted ones; null = as quoted.
     * @return One row per request that falls short; empty when all are covered.
     */
    @AuraEnabled
    public static List<ShortfallDTO> findShortfalls(List<Id> requestIds, Decimal approvedHours) {
        List<ShortfallDTO> rows = new List<ShortfallDTO>();
        for (WorkRequest__c req : [
            SELECT QuotedHoursNumber__c, RequestedBudgetIncreaseNumber__c, WorkItemId__r.Name,
                   WorkItemId__r.BriefDescriptionTxt__c, WorkItemId__r.ClientPreApprovedHoursNumber__c,
                   WorkItemId__r.TotalLoggedHoursSum__c
            FROM WorkRequest__c
            WHERE Id IN :requestIds
            WITH SYSTEM_MODE
        ]) {
            WorkItem__c wi = req.WorkItemId__r;
            Boolean isExtra = req.RequestedBudgetIncreaseNumber__c != null && req.RequestedBudgetIncreaseNumber__c > 0;
            Decimal approving = orZero(approvedHours == null ? req.QuotedHoursNumber__c : approvedHours);
            Decimal used = orZero(wi.TotalLoggedHoursSum__c);
            Decimal over = used - approving - (isExtra ? orZero(wi.ClientPreApprovedHoursNumber__c) : 0);
            if (over > 0) {
                ShortfallDTO row = new ShortfallDTO();
                row.requestId = req.Id;
                row.itemLabel = String.isBlank(wi.BriefDescriptionTxt__c) ? wi.Name : wi.BriefDescriptionTxt__c;
                row.isExtra = isExtra;
                row.usedHours = used;
                row.approvingHours = approving;
                row.overHours = over;
                rows.add(row);
            }
        }
        return rows;
    }

    private static Decimal orZero(Decimal value) {
        return value == null ? 0 : value;
    }
}
