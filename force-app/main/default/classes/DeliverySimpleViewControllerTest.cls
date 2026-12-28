/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliverySimpleViewController: it hides only the extras,
 *               gives back exactly what was set before, and is for admins.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliverySimpleViewControllerTest {

    /** @description On hides the extras and keeps the loop; off returns the choices made one by one. */
    @IsTest
    static void testOnTopOfOwnChoices() {
        DeliveryHomeVisibilityController.setHiddenHomeComponents(new Map<String, Boolean>{ 'deliveryIntakeQueue' => true });
        Map<String, Boolean> homeBefore = DeliveryHomeVisibilityController.getHiddenHomeComponents();
        Map<String, Boolean> tabsBefore = DeliveryTabVisibilityController.getHiddenWorkspaceTabs();

        Test.startTest();
        System.assertEquals(true, DeliverySimpleViewController.setOn(true), 'on');
        Map<String, Boolean> home = DeliveryHomeVisibilityController.getHiddenHomeComponents();
        Map<String, Boolean> tabs = DeliveryTabVisibilityController.getHiddenWorkspaceTabs();
        System.assertEquals(true, home.get('deliveryPacingForecast'), 'an extra card goes');
        System.assertEquals(false, home.get('deliveryApprovalQueue'), 'approvals stay');
        System.assertEquals(true, home.get('deliveryIntakeQueue'), 'what was hidden by hand stays hidden');
        System.assertEquals(true, tabs.get('activity'), 'an extra tab goes');
        for (String needed : new List<String>{ 'intake', 'board', 'timeline', 'newRequest', 'documents', 'approvals', 'closeouts' }) {
            System.assertEquals(false, tabs.get(needed), needed + ' stays');
        }
        System.assertEquals(false, DeliverySimpleViewController.setOn(false), 'off');
        Test.stopTest();
        System.assertEquals(homeBefore, DeliveryHomeVisibilityController.getHiddenHomeComponents(), 'Home as it was');
        System.assertEquals(tabsBefore, DeliveryTabVisibilityController.getHiddenWorkspaceTabs(), 'tabs as they were');
    }

    /** @description Someone who isn't an admin can't change it for everyone. */
    @IsTest
    static void testAdminsOnly() {
        DeliveryAccessService.adminOverride = false;
        Boolean refused = false;
        Test.startTest();
        try {
            DeliverySimpleViewController.setOn(true);
        } catch (AuraHandledException e) {
            refused = true;
        }
        Test.stopTest();
        System.assert(refused, 'refused');
        System.assertEquals(false, DeliverySimpleViewController.isOn(), 'unchanged');
    }
}
