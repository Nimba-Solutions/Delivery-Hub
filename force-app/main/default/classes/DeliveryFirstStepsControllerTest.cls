/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryFirstStepsController: an empty org gets from
 *               nothing to an offer, ticks come from real records, and nobody
 *               but an admin sees or changes anything.
 * @author       Cloud Nimbus LLC
 */
@IsTest
@SuppressWarnings('PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
private class DeliveryFirstStepsControllerTest {

    private static String refusalFrom(String step, Id clientId) {
        try {
            if (step == 'no name') {
                DeliveryFirstStepsController.saveClient(null, ' ', null, 100);
            } else if (step == 'no company') {
                DeliveryFirstStepsController.saveCompany('');
            } else if (step == 'company') {
                DeliveryFirstStepsController.saveCompany('Acme Web Studio');
            } else if (step == 'setup') {
                DeliveryFirstStepsController.setUp();
            } else if (step == 'bad email') {
                DeliveryFirstStepsController.saveClient(null, 'Acme Bakery', 'not an email', 100);
            } else if (step == 'not a client') {
                DeliveryFirstStepsController.saveClient([SELECT Id FROM NetworkEntity__c WHERE EntityTypePk__c = 'Vendor'].Id, 'Acme', null, 100);
            } else if (step == 'no rate') {
                DeliveryFirstStepsController.saveClient(null, 'Acme Bakery', null, 0);
            } else if (step == 'client') {
                DeliveryFirstStepsController.saveClient(null, 'Acme Bakery', null, 100);
            } else if (step == 'approver') {
                DeliveryFirstStepsController.saveApprover(UserInfo.getUserId());
            } else if (step == 'nobody') {
                DeliveryFirstStepsController.saveApprover(null);
            } else if (step == 'no title') {
                DeliveryFirstStepsController.saveItem('', null, clientId);
            } else if (step == 'no client') {
                DeliveryFirstStepsController.saveItem('Order form', null, null);
            } else {
                DeliveryFirstStepsController.saveItem('Order form', null, clientId);
            }
        } catch (AuraHandledException e) {
            return 'refused';
        }
        return null;
    }

    /** @description Following only the steps ends with an offer waiting for the approver, and the card goes away. */
    @IsTest
    static void testEmptyOrgToFirstOffer() {
        DeliveryFirstStepsController.Steps s = DeliveryFirstStepsController.getSteps();
        System.assertEquals(true, s.show, 'an empty org sees it');
        System.assertEquals(null, s.clientId, 'nothing made up');
        System.assertEquals(null, s.itemId, 'nothing made up');
        System.assertEquals(false, s.isSetUp, 'no settings yet');

        DeliveryFirstStepsController.setUp();
        System.assertEquals(true, DeliveryFirstStepsController.getSteps().isSetUp, 'set up');
        DeliveryHubSettings__c made = DeliveryHubSettings__c.getOrgDefaults();
        System.assertNotEquals(null, made.DisableSyncCaptureDateTime__c, 'sync starts off');
        System.assertEquals(null, made.EnableEmailNotificationsDateTime__c, 'and so does email');
        System.assertEquals(4, [SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name LIKE 'Delivery Hub Sync -%'], 'jobs started');
        DeliveryFirstStepsController.saveCompany('Acme Web Studio');
        DeliveryFirstStepsController.saveClient(null, ' Acme Bakery ', 'orders@example.com', 100);
        DeliveryFirstStepsController.saveApprover(UserInfo.getUserId());
        s = DeliveryFirstStepsController.getSteps();
        System.assertEquals('Acme Web Studio', s.companyName, 'the name on invoices');
        System.assertEquals('Acme Bakery', s.clientName, 'client');
        System.assertEquals(100, s.rate, 'rate');
        System.assertEquals(UserInfo.getName(), s.approverName, 'approver');
        Id itemId = DeliveryFirstStepsController.saveItem('Order form', 'If pickup < 2 days\nsay so', s.clientId);
        WorkItem__c item = [SELECT DetailsTxt__c, ClientNetworkEntityLookup__c, ActivatedDateTime__c FROM WorkItem__c WHERE Id = :itemId];
        System.assert(item.DetailsTxt__c.contains('2 days') && item.DetailsTxt__c.contains('say so'), 'arrives whole: ' + item.DetailsTxt__c);
        System.assertEquals(s.clientId, item.ClientNetworkEntityLookup__c, 'for the client');
        System.assertNotEquals(null, item.ActivatedDateTime__c, 'not stuck in Intake');
        s = DeliveryFirstStepsController.getSteps();
        System.assertEquals(true, s.show, 'one step left');
        System.assertEquals(false, s.isSent, 'and this is it');

        Test.startTest();
        DeliveryOfferPanelController.sendOffer(itemId, 6, UserInfo.getUserId());
        Test.stopTest();
        System.assertEquals(false, DeliveryFirstStepsController.getSteps().show, 'all done, so it is gone');
    }

    /** @description A client without a rate is completed, not added twice. */
    @IsTest
    static void testFillsInTheRate() {
        NetworkEntity__c c = new NetworkEntity__c(Name = 'Acme Bakery', EntityTypePk__c = 'Client', StatusPk__c = 'Active');
        insert c;
        Test.startTest();
        DeliveryFirstStepsController.Steps s = DeliveryFirstStepsController.getSteps();
        System.assertEquals(null, s.rate, 'the rate is still open');
        DeliveryFirstStepsController.saveClient(s.clientId, s.clientName, null, 95.5);
        Test.stopTest();
        System.assertEquals(95.5, DeliveryFirstStepsController.getSteps().rate, 'filled in');
        System.assertEquals(1, [SELECT COUNT() FROM NetworkEntity__c WHERE EntityTypePk__c = 'Client'], 'still one');
    }

    /** @description Mistakes are refused, and so is everyone who isn't an admin. */
    @IsTest
    static void testRefusals() {
        NetworkEntity__c c = new NetworkEntity__c(Name = 'Acme Bakery', EntityTypePk__c = 'Client', StatusPk__c = 'Active');
        insert c;
        DeliveryFirstStepsController.saveCompany('Acme Web Studio');
        Test.startTest();
        for (String step : new List<String>{ 'company', 'bad email', 'not a client', 'no company', 'no name', 'no rate', 'nobody', 'no title', 'no client' }) {
            System.assertEquals('refused', refusalFrom(step, c.Id), step);
        }
        DeliveryAccessService.adminOverride = false;
        for (String step : new List<String>{ 'setup', 'company', 'client', 'approver', 'item' }) {
            System.assertEquals('refused', refusalFrom(step, c.Id), step + ' without the role');
        }
        DeliveryFirstStepsController.Steps s = DeliveryFirstStepsController.getSteps();
        Test.stopTest();
        System.assertEquals(false, s.show, 'hidden');
        System.assertEquals(null, s.clientName, 'and says nothing');
        System.assertEquals(0, [SELECT COUNT() FROM WorkItem__c], 'nothing made');
    }
}
