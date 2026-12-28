/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Backs the Proof panel on the work item page: the newest
 *               picture whose name starts with "Before", the newest whose name
 *               starts with "After", and the written summary of how the work
 *               was checked. Ordinary attached files, so anyone can add proof
 *               by attaching two pictures.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity')
public with sharing class DeliveryWorkItemProofController {

    private static final Set<String> IMAGE_TYPES = new Set<String>{ 'png', 'jpg', 'jpeg', 'gif', 'webp' };

    /**
     * @description What the Proof panel shows. Any part can be missing.
     */
    public class ProofDTO {
        @AuraEnabled public PictureDTO before;
        @AuraEnabled public PictureDTO after;
        @AuraEnabled public String summary;
        @AuraEnabled public Datetime checkedAt;
    }

    /**
     * @description One attached picture.
     */
    public class PictureDTO {
        @AuraEnabled public Id documentId;
        @AuraEnabled public Id versionId;
        @AuraEnabled public String title;
    }

    /**
     * @description Proof for one work item.
     * @param workItemId The work item.
     * @return Proof, or null when the running user cannot see the item.
     */
    @AuraEnabled(cacheable=true)
    public static ProofDTO getProof(Id workItemId) {
        List<WorkItem__c> found = [
            SELECT ProofSummaryTxt__c, ProofCheckedDateTime__c
            FROM WorkItem__c WHERE Id = :workItemId WITH SYSTEM_MODE
        ];
        if (found.isEmpty()) {
            return null;
        }
        ProofDTO proof = new ProofDTO();
        proof.summary = found[0].ProofSummaryTxt__c;
        proof.checkedAt = found[0].ProofCheckedDateTime__c;
        for (ContentDocumentLink link : [
            SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.FileExtension,
                   ContentDocument.LatestPublishedVersionId
            FROM ContentDocumentLink
            WHERE LinkedEntityId = :workItemId
            WITH SYSTEM_MODE
            ORDER BY ContentDocument.LastModifiedDate DESC, ContentDocumentId DESC
            LIMIT 500
        ]) {
            String title = link.ContentDocument.Title == null ? '' : link.ContentDocument.Title.trim().toLowerCase();
            String extension = link.ContentDocument.FileExtension;
            if (extension == null || !IMAGE_TYPES.contains(extension.toLowerCase())) {
                continue;
            }
            if (proof.before == null && title.startsWith('before')) {
                proof.before = toPicture(link);
            } else if (proof.after == null && title.startsWith('after')) {
                proof.after = toPicture(link);
            }
        }
        return proof;
    }

    private static PictureDTO toPicture(ContentDocumentLink link) {
        PictureDTO picture = new PictureDTO();
        picture.documentId = link.ContentDocumentId;
        picture.versionId = link.ContentDocument.LatestPublishedVersionId;
        picture.title = link.ContentDocument.Title;
        return picture;
    }
}
