/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryHoursApprovalController and the billing rule
 *               it switches: unmarked hours are listed and approved with who
 *               and when, the switch can't turn on too early, and invoices are
 *               unchanged until it does.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryHoursApprovalControllerTest {

    private static final Date DAY = Date.today().toStartOfMonth();

    private static WorkItem__c item() {
        return TestDataFactory.createWorkItem(new Map<String, Object>{
            'BriefDescriptionTxt__c' => 'Order form', 'ClientNetworkEntityLookup__c' => TestDataFactory.defaultClient().Id });
    }

    private static WorkLog__c log(WorkItem__c wi, Decimal hours, String status) {
        return TestDataFactory.createWorkLog(wi.Id, hours, DAY, new Map<String, Object>{ 'StatusPk__c' => status });
    }

    private static Decimal invoicedHours(WorkItem__c wi) {
        Decimal total = 0;
        for (WorkLog__c wl : DeliveryBillableHoursService.billable(wi.ClientNetworkEntityLookup__c, DAY, DAY.addMonths(1).addDays(-1))) {
            total += wl.HoursLoggedNumber__c;
        }
        return total;
    }

    private static String refusalFrom(String action) {
        try {
            if (action == 'read') {
                DeliveryHoursApprovalController.getUnmarked();
            } else if (action == 'approve') {
                DeliveryHoursApprovalController.approveUnmarked(null, true, Datetime.now());
            } else if (action == 'no time') {
                DeliveryHoursApprovalController.approveUnmarked(null, true, null);
            } else {
                DeliveryHoursApprovalController.setApprovedOnly(true);
            }
        } catch (AuraHandledException e) {
            return 'refused';
        }
        return null;
    }

    /** @description Unmarked hours are listed by item; approving stamps who and when and leaves other rows alone. */
    @IsTest
    static void testApprovesUnmarkedHours() {
        WorkItem__c wi = item();
        WorkItem__c other = TestDataFactory.createWorkItem(new Map<String, Object>());
        log(wi, 2, null);
        log(wi, 3, null);
        log(other, 1, null);
        WorkLog__c draft = log(wi, 4, 'Draft');

        DeliveryHoursApprovalController.Unmarked before = DeliveryHoursApprovalController.getUnmarked();
        System.assertEquals(3, before.lines, 'unmarked only');
        System.assertEquals(6, before.hours, 'their hours');
        System.assertEquals(2, before.rows.size(), 'one row per item');
        System.assertEquals(false, before.approvedOnly, 'off by default');

        Test.startTest();
        DeliveryHoursApprovalController.ApproveResult one =
            DeliveryHoursApprovalController.approveUnmarked(wi.Id, false, Datetime.now().addMinutes(1));
        System.assertEquals(5, one.hours, 'one item');
        System.assertEquals(0, one.left, 'all of it');
        DeliveryHoursApprovalController.approveUnmarked(null, true, Datetime.now().addMinutes(1));
        Test.stopTest();

        System.assertEquals(0, DeliveryHoursApprovalController.getUnmarked().lines, 'none left');
        for (WorkLog__c wl : [SELECT ApprovedDateTime__c, ApprovedByTxt__c FROM WorkLog__c WHERE StatusPk__c = 'Approved']) {
            System.assertNotEquals(null, wl.ApprovedDateTime__c, 'when');
            System.assert(wl.ApprovedByTxt__c.contains(UserInfo.getUserId()), 'who');
        }
        System.assertEquals('Draft', [SELECT StatusPk__c FROM WorkLog__c WHERE Id = :draft.Id].StatusPk__c, 'drafts are not swept up');
    }

    /** @description Hours on no item are one group of their own; approving them touches nothing else. */
    @IsTest
    static void testNoItemIsNotEverything() {
        WorkItem__c wi = item();
        log(wi, 2, null);
        WorkLog__c loose = log(wi, 1, null);
        loose.WorkItemLookup__c = null;
        update loose;
        Test.startTest();
        DeliveryHoursApprovalController.ApproveResult r =
            DeliveryHoursApprovalController.approveUnmarked(null, false, Datetime.now().addMinutes(1));
        Test.stopTest();
        System.assertEquals(1, r.lines, 'only the line on no item');
        System.assertEquals(2, DeliveryHoursApprovalController.getUnmarked().hours, 'the other still waits');
    }

    /** @description Works in batches, and takes nothing that arrived after the list was read. */
    @IsTest
    static void testBatchesAndLateArrivals() {
        WorkItem__c wi = item();
        log(wi, 1, null);
        log(wi, 1, null);
        log(wi, 1, null);
        DeliveryHoursApprovalController.batchSize = 2;
        Test.startTest();
        System.assertEquals(0, DeliveryHoursApprovalController.approveUnmarked(null, true, Datetime.now().addDays(-1)).lines,
            'nothing newer than the list');
        DeliveryHoursApprovalController.ApproveResult r =
            DeliveryHoursApprovalController.approveUnmarked(null, true, Datetime.now().addMinutes(1));
        Test.stopTest();
        System.assertEquals(2, r.lines, 'one batch');
        System.assertEquals(1, r.left, 'and says there is more');
    }

    /** @description The switch waits for unmarked hours; until it is on, invoices are as before. */
    @IsTest
    static void testSwitchCannotDropHours() {
        WorkItem__c wi = item();
        log(wi, 2, null);
        log(wi, 3, 'Approved');
        log(wi, 4, 'Draft');
        log(wi, 5, 'Rejected');
        System.assertEquals(5, invoicedHours(wi), 'unmarked and approved are billed, as always');
        System.assertEquals('refused', refusalFrom('switch'), 'not while unmarked hours exist');
        System.assertEquals(5, invoicedHours(wi), 'still the same');

        Test.startTest();
        DeliveryHoursApprovalController.approveUnmarked(null, true, Datetime.now().addMinutes(1));
        DeliveryHoursApprovalController.setApprovedOnly(true);
        Test.stopTest();
        System.assertEquals(true, DeliveryHoursApprovalController.getUnmarked().approvedOnly, 'on');
        System.assertEquals(5, invoicedHours(wi), 'nothing dropped off');

        log(wi, 7, null);
        System.assertEquals(5, invoicedHours(wi), 'new unmarked hours wait');
        System.assertEquals(7, DeliveryHoursApprovalController.getUnmarked().hours, 'and are listed');
        DeliveryHoursApprovalController.setApprovedOnly(false);
        System.assertEquals(12, invoicedHours(wi), 'off again bills them as before');
    }

    /** @description Marking hours approved does not send them to another org a second time. */
    @IsTest
    static void testMarkingDoesNotSendAgain() {
        WorkItem__c wi = item();
        log(wi, 2, null);
        Integer sent = [SELECT COUNT() FROM SyncItem__c];
        Test.startTest();
        DeliveryHoursApprovalController.approveUnmarked(null, true, Datetime.now().addMinutes(1));
        Test.stopTest();
        System.assertEquals(sent, [SELECT COUNT() FROM SyncItem__c], 'no new message');
    }

    /** @description Only an admin can read, approve or switch. */
    @IsTest
    static void testAdminOnly() {
        log(item(), 2, null);
        System.assertEquals('refused', refusalFrom('no time'), 'needs the moment the list was read');
        DeliveryAccessService.adminOverride = false;
        for (String action : new List<String>{ 'read', 'approve', 'switch' }) {
            System.assertEquals('refused', refusalFrom(action), action);
        }
        System.assertEquals(1, [SELECT COUNT() FROM WorkLog__c WHERE StatusPk__c = NULL], 'nothing changed');
    }
}
