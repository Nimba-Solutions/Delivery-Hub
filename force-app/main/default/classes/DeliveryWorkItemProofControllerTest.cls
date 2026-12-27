/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryWorkItemProofController: picks the newest
 *               before and after pictures, ignores other files, and reports
 *               missing proof as missing.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryWorkItemProofControllerTest {

    private static void attach(Id workItemId, String title, String fileName) {
        insert new ContentVersion(
            Title = title, PathOnClient = fileName, VersionData = Blob.valueOf('x'),
            FirstPublishLocationId = workItemId
        );
    }

    /**
     * @description Before and after are matched by name in any letter case.
     *              Documents and unrelated pictures are ignored.
     */
    @IsTest
    static void testFindsBeforeAndAfter() {
        WorkItem__c wi = TestDataFactory.createWorkItem(new Map<String, Object>{
            'ProofSummaryTxt__c' => 'All tests passed', 'ProofCheckedDateTime__c' => Datetime.now()
        });
        attach(wi.Id, 'before - list', 'a.png');
        attach(wi.Id, 'After - list', 'b.PNG');
        attach(wi.Id, 'After notes', 'c.txt');
        attach(wi.Id, 'Logo', 'd.png');

        Test.startTest();
        DeliveryWorkItemProofController.ProofDTO proof = DeliveryWorkItemProofController.getProof(wi.Id);
        Test.stopTest();

        System.assertEquals('before - list', proof.before.title, 'before picture');
        System.assertEquals('After - list', proof.after.title, 'after picture, not the text file');
        System.assertNotEquals(null, proof.after.versionId, 'version to show');
        System.assertEquals('All tests passed', proof.summary, 'summary');
        System.assertNotEquals(null, proof.checkedAt, 'check time');
    }

    /**
     * @description No proof is reported as no proof, and an unknown item as
     *              null.
     */
    @IsTest
    static void testMissingProof() {
        WorkItem__c wi = TestDataFactory.createWorkItem(null);
        Id goneId = TestDataFactory.createWorkItem(null).Id;
        delete [SELECT Id FROM WorkItem__c WHERE Id = :goneId];

        Test.startTest();
        DeliveryWorkItemProofController.ProofDTO proof = DeliveryWorkItemProofController.getProof(wi.Id);
        Test.stopTest();

        System.assertEquals(null, proof.before, 'no before');
        System.assertEquals(null, proof.after, 'no after');
        System.assertEquals(null, proof.checkedAt, 'never checked');
        System.assertEquals(null, DeliveryWorkItemProofController.getProof(goneId), 'item gone');
    }
}
