/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryDocDeferralService — put-off
 *               hours leave the period, come back on the invoice of the period
 *               they are released into, and keep their text and work date. Rows
 *               deferred the first way (Draft + tag) can still be billed.
 * @author Cloud Nimbus LLC
 */
@IsTest
@SuppressWarnings('PMD.ApexDoc')
private class DeliveryDocDeferralServiceTest {

    private static final Date MILESTONE = Date.newInstance(2026, 6, 15);
    private static final String ORIGINAL_DESC = 'QuickBooks integration scaffold';

    @TestSetup
    static void setupData() {
        DeliveryTriggerControl.disableAfterLogic();

        NetworkEntity__c client = new NetworkEntity__c(
            Name = 'Defer Test Client',
            EntityTypePk__c = 'Client',
            StatusPk__c = 'Active'
        );
        NetworkEntity__c vendor = new NetworkEntity__c(
            Name = 'Defer Test Vendor',
            EntityTypePk__c = 'Vendor',
            StatusPk__c = 'Active'
        );
        insert new List<NetworkEntity__c>{ client, vendor };

        WorkItem__c workItem = new WorkItem__c(
            BriefDescriptionTxt__c       = 'Defer Test Item',
            StageNamePk__c               = 'In Development',
            ClientNetworkEntityLookup__c = client.Id
        );
        insert workItem;

        WorkRequest__c request = new WorkRequest__c(
            WorkItemId__c           = workItem.Id,
            DeliveryEntityLookup__c = vendor.Id,
            QuotedHoursNumber__c    = 20,
            HourlyRateCurrency__c   = 100,
            StatusPk__c             = 'Accepted'
        );
        insert request;

        // Three Approved logs in April that we will defer
        List<WorkLog__c> logs = new List<WorkLog__c>();
        for (Integer i = 0; i < 3; i++) {
            logs.add(new WorkLog__c(
                RequestId__c          = request.Id,
                WorkItemLookup__c     = workItem.Id,
                HoursLoggedNumber__c  = 2.0 + i,
                WorkDateDate__c       = Date.newInstance(2026, 4, 10 + i),
                WorkDescriptionTxt__c = ORIGINAL_DESC + ' #' + i,
                StatusPk__c           = 'Approved'
            ));
        }
        insert logs;

        DeliveryTriggerControl.enableAfterLogic();
    }

    private static List<WorkLog__c> getApprovedLogs() {
        return [
            SELECT Id, StatusPk__c, WorkDescriptionTxt__c, WorkDateDate__c
            FROM WorkLog__c
            WHERE StatusPk__c = 'Approved'
            ORDER BY WorkDateDate__c
        ];
    }

    private static Id getClientId() {
        return [SELECT Id FROM NetworkEntity__c WHERE Name = 'Defer Test Client' LIMIT 1].Id;
    }

    private static List<WorkLog__c> all(List<Id> ids) {
        return [
            SELECT StatusPk__c, WorkDateDate__c, WorkDescriptionTxt__c, BillLaterDateTime__c, BillLaterUntilDate__c, BillInPeriodDate__c
            FROM WorkLog__c WHERE Id IN :ids ORDER BY WorkDateDate__c
        ];
    }

    private static List<Id> ids() {
        List<Id> out = new List<Id>();
        for (WorkLog__c wl : getApprovedLogs()) {
            out.add(wl.Id);
        }
        return out;
    }

    private static Integer listed(Integer month) {
        Date first = Date.newInstance(2026, month, 1);
        return DeliveryDocDeferralService.getWorkLogsForEntityPeriod(getClientId(), first, first.addMonths(1).addDays(-1)).size();
    }

    @IsTest
    static void testDeferTakesHoursOffThePeriodAndKeepsThem() {
        List<Id> ids = ids();
        Test.startTest();
        System.assertEquals(3, DeliveryDocDeferralService.deferWorkLogs(ids, MILESTONE, 'Client dispute'), 'all three');
        Test.stopTest();
        System.assertEquals(0, listed(4), 'off the April invoice');
        for (WorkLog__c wl : all(ids)) {
            System.assertEquals('Approved', wl.StatusPk__c, 'still approved');
            System.assertEquals(MILESTONE, wl.BillLaterUntilDate__c, 'waits for the milestone');
            System.assert(wl.WorkDescriptionTxt__c.startsWith(ORIGINAL_DESC), 'text untouched');
        }
    }

    @IsTest
    static void testReleaseBillsInThePeriodWithoutMovingTheWorkDate() {
        List<Id> ids = ids();
        DeliveryDocDeferralService.deferWorkLogs(ids, MILESTONE, 'x');
        Test.startTest();
        System.assertEquals(0, DeliveryDocDeferralService.releaseDeferredForPeriod(
            getClientId(), Date.newInstance(2026, 5, 1), Date.newInstance(2026, 5, 31)), 'not due in May');
        System.assertEquals(3, DeliveryDocDeferralService.releaseDeferredForPeriod(
            getClientId(), Date.newInstance(2026, 6, 1), Date.newInstance(2026, 6, 30)), 'due in June');
        Test.stopTest();
        System.assertEquals(3, listed(6), 'on the June invoice');
        System.assertEquals(0, listed(4), 'and only there');
        System.assertEquals(Date.newInstance(2026, 4, 10), all(ids)[0].WorkDateDate__c, 'the work date is a fact');
    }

    @IsTest
    static void testOldTaggedRowIsNotApprovedByAccidentAndCanBeReleased() {
        Id oldId = ids()[0];
        update new WorkLog__c(Id = oldId, StatusPk__c = 'Draft', WorkDescriptionTxt__c = '[DEFERRED to 2026-06-15] ' + ORIGINAL_DESC);
        Test.startTest();
        DeliveryTimeLoggerController.decideWorkLogs(new List<Id>{ oldId }, true);
        System.assertEquals('Draft', all(new List<Id>{ oldId })[0].StatusPk__c, 'a normal approval leaves it alone');
        System.assertEquals(1, DeliveryDocDeferralService.releaseDeferredForPeriod(
            getClientId(), Date.newInstance(2026, 6, 1), Date.newInstance(2026, 6, 30)), 'released on purpose');
        Test.stopTest();
        WorkLog__c after = all(new List<Id>{ oldId })[0];
        System.assertEquals('Approved', after.StatusPk__c, 'billable');
        System.assertEquals(ORIGINAL_DESC, after.WorkDescriptionTxt__c, 'tag gone');
        System.assertEquals(1, listed(6), 'on the June invoice');
    }

    @IsTest
    static void testDeferWithEmptyListThrows() {
        Boolean threw = false;
        try {
            DeliveryDocDeferralService.deferWorkLogs(new List<Id>(), MILESTONE, 'x');
        } catch (AuraHandledException ex) {
            threw = true;
        }
        System.assert(threw, 'Empty list must raise AuraHandledException.');
    }

    @IsTest
    static void testGetWorkLogsForEntityPeriodReturnsApprovedInRange() {
        Id clientId = getClientId();
        Test.startTest();
        List<WorkLog__c> result = DeliveryDocDeferralService.getWorkLogsForEntityPeriod(
            clientId,
            Date.newInstance(2026, 4, 1),
            Date.newInstance(2026, 4, 30)
        );
        Test.stopTest();
        System.assertEquals(3, result.size(), 'All 3 April Approved logs should return.');
    }

    @IsTest
    static void testReleaseWithNullEntityThrows() {
        Boolean threw = false;
        try {
            DeliveryDocDeferralService.releaseDeferredForPeriod(
                null, Date.today(), Date.today().addDays(10)
            );
        } catch (AuraHandledException ex) {
            threw = true;
        }
        System.assert(threw, 'Null entity must raise AuraHandledException.');
    }
}
