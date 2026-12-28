/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryDraftItemController: drafts are private to
 *               the person who captured them, accept creates one work item with
 *               its dependencies, reject keeps the reason, and a private quote
 *               never reaches the work item.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryDraftItemControllerTest {

    private static final String QUOTE = 'private remark, do not share';

    private static DraftItem__c draft(Integer sortOrder, String waitsOn) {
        return new DraftItem__c(
            BriefDescriptionTxt__c = 'Draft ' + sortOrder,
            DetailsTxt__c = 'Line one <b>\nLine two',
            AcceptanceCriteriaTxt__c = 'It works',
            SourceQuoteTxt__c = QUOTE,
            SourceNoteTxt__c = 'Whole note. ' + QUOTE,
            SourceLabelTxt__c = 'Voice note, 27 Dec',
            BatchKeyTxt__c = 'batch-1',
            SortOrderNumber__c = sortOrder,
            WaitsOnTxt__c = waitsOn,
            EstimatedHoursNumber__c = 3
        );
    }

    private static List<DraftItem__c> seed() {
        List<DraftItem__c> drafts = new List<DraftItem__c>{ draft(1, null), draft(2, '1'), draft(3, '1, 2, 9, x') };
        insert drafts;
        return drafts;
    }

    /**
     * @description Open drafts come back in order, with the quote and the
     *              titles of what they wait on. Unknown numbers are ignored.
     */
    @IsTest
    static void testListsOpenDrafts() {
        seed();
        Test.startTest();
        List<DeliveryDraftItemController.DraftDTO> rows = DeliveryDraftItemController.getOpenDrafts();
        Test.stopTest();
        System.assertEquals(3, rows.size(), 'all open drafts listed');
        System.assertEquals('Draft 1', rows[0].briefDescription, 'in batch order');
        System.assertEquals(QUOTE, rows[0].sourceQuote, 'own words shown');
        System.assertEquals('It works', rows[0].acceptanceCriteria, 'everything accept copies is shown first');
        System.assertEquals(3, rows[0].estimatedHours, 'hours shown first');
        System.assertEquals(true, rows[0].hasNote, 'note kept');
        System.assertEquals(0, rows[0].waitsOn.size(), 'first waits on nothing');
        System.assertEquals(new List<String>{ 'Draft 1', 'Draft 2' }, rows[2].waitsOn, 'titles, not numbers');
    }

    /**
     * @description Another app user sees none of my drafts and cannot act on
     *              one even with its id.
     */
    @IsTest
    static void testDraftsArePrivate() {
        List<DraftItem__c> drafts = seed();
        User other = new User(
            Alias = 'drftoth', Email = 'draft.other@example.com', LastName = 'Other',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/New_York',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id,
            UserName = 'draft.other.' + System.now().getTime() + '@example.com'
        );
        insert other;

        Boolean blocked = false;
        Integer seen;
        Test.startTest();
        System.runAs(other) {
            // The app may have given it to the new user already.
            if ([SELECT COUNT() FROM PermissionSetAssignment
                 WHERE AssigneeId = :other.Id AND PermissionSet.Name = 'DeliveryHubApp'] == 0) {
                insert new PermissionSetAssignment(
                    AssigneeId = other.Id,
                    PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'DeliveryHubApp' LIMIT 1].Id
                );
            }
        }
        System.runAs(other) {
            seen = DeliveryDraftItemController.getOpenDrafts().size();
            try {
                DeliveryDraftItemController.acceptDraft(drafts[0].Id);
            } catch (AuraHandledException e) {
                blocked = true;
            }
        }
        Test.stopTest();
        System.assertEquals(0, seen, 'another user sees no drafts');
        System.assert(blocked, 'another user cannot accept my draft');
        System.assertEquals(0, [SELECT COUNT() FROM WorkItem__c], 'no work item created');
    }

    /**
     * @description Accept creates one active work item, escapes markup, and
     *              keeps the quote and the note out of it.
     */
    @IsTest
    static void testAcceptCreatesWorkItem() {
        List<DraftItem__c> drafts = seed();
        Test.startTest();
        Id workItemId = DeliveryDraftItemController.acceptDraft(drafts[0].Id);
        Test.stopTest();

        WorkItem__c wi = [
            SELECT BriefDescriptionTxt__c, DetailsTxt__c, AcceptanceCriteriaTxt__c, StageNamePk__c,
                   ActivatedDateTime__c, EstimatedHoursNumber__c
            FROM WorkItem__c WHERE Id = :workItemId
        ];
        System.assertEquals('Draft 1', wi.BriefDescriptionTxt__c, 'title carried over');
        System.assertEquals('Ready for Sizing', wi.StageNamePk__c, 'starts at the front of the workflow');
        System.assertNotEquals(null, wi.ActivatedDateTime__c, 'on the list, not back in Intake');
        System.assertEquals(3, wi.EstimatedHoursNumber__c, 'hours carried over');
        System.assert(wi.DetailsTxt__c.contains('&lt;b&gt;'), 'markup escaped: ' + wi.DetailsTxt__c);
        System.assert(!wi.DetailsTxt__c.contains(QUOTE), 'private quote stays on the draft');
        System.assertEquals(2, DeliveryDraftItemController.getOpenDrafts().size(), 'accepted draft leaves the list');
        System.assertEquals(workItemId,
            [SELECT WorkItemLookup__c FROM DraftItem__c WHERE Id = :drafts[0].Id].WorkItemLookup__c, 'linked');
    }

    /**
     * @description Text that fits the draft but not the work item is refused,
     *              and the draft stays open with its text whole.
     */
    @IsTest
    static void testAcceptRefusesTextTooLongForTheItem() {
        DraftItem__c d = seed()[0];
        d.AcceptanceCriteriaTxt__c = '&'.repeat(20000);
        update d;
        Boolean refused = false;
        Test.startTest();
        try {
            DeliveryDraftItemController.acceptDraft(d.Id);
        } catch (AuraHandledException e) {
            refused = true;
        }
        Test.stopTest();
        System.assert(refused, 'refused');
        System.assertEquals(0, [SELECT COUNT() FROM WorkItem__c], 'no work item created');
        d = [SELECT AcceptanceCriteriaTxt__c, AcceptedDateTime__c FROM DraftItem__c WHERE Id = :d.Id];
        System.assertEquals(20000, d.AcceptanceCriteriaTxt__c.length(), 'text whole');
        System.assertEquals(null, d.AcceptedDateTime__c, 'still open');
    }

    /**
     * @description The number in that refusal is what the person has to cut,
     *              never more than they typed, however the text expands.
     */
    @IsTest
    static void testCharactersOverCountsTypedCharacters() {
        Test.startTest();
        System.assertEquals(0, DeliveryDraftItemController.charactersOver(null, 10), 'nothing typed');
        System.assertEquals(0, DeliveryDraftItemController.charactersOver('a'.repeat(10), 10), 'fits exactly');
        System.assertEquals(3, DeliveryDraftItemController.charactersOver('a'.repeat(13), 10), 'plain text');
        System.assertEquals(8, DeliveryDraftItemController.charactersOver('&'.repeat(10), 10), 'each & takes five');
        System.assertEquals(1, DeliveryDraftItemController.charactersOver('aaaaaa\n\n', 10), 'six letters and one line break fill ten');
        Test.stopTest();
    }

    /**
     * @description A draft lists only the undecided drafts it waits on as
     *              drafts, even when another draft has the same title.
     */
    @IsTest
    static void testAcceptedBlockerIsNoLongerADraft() {
        List<DraftItem__c> drafts = seed();
        Test.startTest();
        List<String> before = waitsOnDraftsOf(drafts[1].Id);
        DeliveryDraftItemController.acceptDraft(drafts[0].Id);
        update new DraftItem__c(Id = drafts[2].Id, BriefDescriptionTxt__c = 'Draft 1');
        List<String> after = waitsOnDraftsOf(drafts[1].Id);
        Test.stopTest();
        System.assertEquals(new List<String>{ 'Draft 1' }, before, 'still a draft');
        System.assertEquals(0, after.size(), 'accepted, whatever other drafts are called');
    }

    private static List<String> waitsOnDraftsOf(Id draftId) {
        for (DeliveryDraftItemController.DraftDTO d : DeliveryDraftItemController.getOpenDrafts()) {
            if (d.draftId == draftId) {
                return d.waitsOnDrafts;
            }
        }
        return null;
    }

    /**
     * @description Dependencies appear once both sides are accepted, whichever
     *              was accepted first.
     */
    @IsTest
    static void testAcceptLinksDependenciesInAnyOrder() {
        List<DraftItem__c> drafts = seed();
        Test.startTest();
        Id third = DeliveryDraftItemController.acceptDraft(drafts[2].Id);
        System.assertEquals(0, [SELECT COUNT() FROM WorkItemDependency__c], 'nothing to link yet');
        Id first = DeliveryDraftItemController.acceptDraft(drafts[0].Id);
        Id second = DeliveryDraftItemController.acceptDraft(drafts[1].Id);
        Test.stopTest();

        Set<String> links = new Set<String>();
        for (WorkItemDependency__c d : [
            SELECT BlockingWorkItemLookup__c, BlockedWorkItemLookup__c, TypePk__c FROM WorkItemDependency__c
        ]) {
            System.assertEquals('Blocks', d.TypePk__c, 'a blocking link');
            links.add(d.BlockingWorkItemLookup__c + '>' + d.BlockedWorkItemLookup__c);
        }
        System.assertEquals(
            new Set<String>{ first + '>' + third, first + '>' + second, second + '>' + third }, links,
            'each wait becomes exactly one link');
    }

    /**
     * @description A second accept is refused and makes no second work item.
     */
    @IsTest
    static void testAcceptTwiceMakesOneItem() {
        List<DraftItem__c> drafts = seed();
        Boolean refused = false;
        Test.startTest();
        DeliveryDraftItemController.acceptDraft(drafts[0].Id);
        try {
            DeliveryDraftItemController.acceptDraft(drafts[0].Id);
        } catch (AuraHandledException e) {
            refused = true;
        }
        Test.stopTest();
        System.assert(refused, 'already decided');
        System.assertEquals(1, [SELECT COUNT() FROM WorkItem__c], 'one work item only');
    }

    /**
     * @description Reject needs a reason, keeps it, and creates nothing. A
     *              draft that waited on it says so and can still be accepted.
     */
    @IsTest
    static void testRejectKeepsReason() {
        List<DraftItem__c> drafts = seed();
        Boolean refused = false;
        Test.startTest();
        try {
            DeliveryDraftItemController.rejectDraft(drafts[0].Id, '  ');
        } catch (AuraHandledException e) {
            refused = true;
        }
        DeliveryDraftItemController.rejectDraft(drafts[0].Id, 'Already have this');
        List<DeliveryDraftItemController.DraftDTO> rows = DeliveryDraftItemController.getOpenDrafts();
        Test.stopTest();
        System.assert(refused, 'a blank reason is refused');
        DraftItem__c d = [SELECT RejectReasonTxt__c, RejectedDateTime__c FROM DraftItem__c WHERE Id = :drafts[0].Id];
        System.assertEquals('Already have this', d.RejectReasonTxt__c, 'reason kept');
        System.assertNotEquals(null, d.RejectedDateTime__c, 'stamped');
        System.assertEquals(2, rows.size(), 'gone from the list');
        System.assertEquals(new List<String>{ 'Draft 1 (rejected)' }, rows[0].waitsOn,
            'a rejected blocker is still named, so the gap is visible');
        Id second = DeliveryDraftItemController.acceptDraft(drafts[1].Id);
        System.assertNotEquals(null, second, 'can still be accepted');
        System.assertEquals(0, [SELECT COUNT() FROM WorkItemDependency__c], 'nothing to link to');
    }

    /**
     * @description Drafts that wait on each other, directly or through a
     *              third, are refused. Rejecting one frees the others.
     */
    @IsTest
    static void testCircularWaitRefused() {
        List<DraftItem__c> drafts = new List<DraftItem__c>{ draft(1, '3'), draft(2, '1'), draft(3, '2'), draft(4, '1') };
        insert drafts;
        Integer refused = 0;
        Test.startTest();
        for (Integer i = 0; i < 3; i++) {
            try {
                DeliveryDraftItemController.acceptDraft(drafts[i].Id);
            } catch (AuraHandledException e) {
                refused++;
            }
        }
        System.assertEquals(3, refused, 'each draft in the circle is refused');
        DeliveryDraftItemController.acceptDraft(drafts[3].Id);
        DeliveryDraftItemController.rejectDraft(drafts[2].Id, 'Breaks the circle');
        DeliveryDraftItemController.acceptDraft(drafts[0].Id);
        Test.stopTest();
        System.assertEquals(2, [SELECT COUNT() FROM WorkItem__c], 'the one outside the circle, and the freed one');
    }

    /**
     * @description Edit changes title and details before accepting; a blank
     *              title is refused.
     */
    @IsTest
    static void testEditBeforeAccept() {
        List<DraftItem__c> drafts = seed();
        Boolean refused = false;
        Test.startTest();
        DeliveryDraftItemController.saveDraft(drafts[0].Id, 'Better title', 'New details', 'New check', 8);
        try {
            DeliveryDraftItemController.saveDraft(drafts[0].Id, ' ', 'x', null, null);
        } catch (AuraHandledException e) {
            refused = true;
        }
        Id workItemId = DeliveryDraftItemController.acceptDraft(drafts[0].Id);
        Test.stopTest();
        System.assert(refused, 'blank title refused');
        System.assertEquals('Better title',
            [SELECT BriefDescriptionTxt__c FROM WorkItem__c WHERE Id = :workItemId].BriefDescriptionTxt__c, 'edit used');
        System.assertEquals(8,
            [SELECT EstimatedHoursNumber__c FROM WorkItem__c WHERE Id = :workItemId].EstimatedHoursNumber__c, 'hours used');
    }

    /**
     * @description A message arrives once: the same key is refused, whatever
     *              its case. Its next step is shown, and stays off the work item.
     */
    @IsTest
    static void testMessageArrivesOnceWithANextStep() {
        DraftItem__c d = draft(1, null);
        d.MessageKeyTxt__c = 'email-abc#1';
        d.NextStepTxt__c = 'Ask which phone they used';
        insert d;
        DraftItem__c again = draft(1, null);
        again.MessageKeyTxt__c = 'EMAIL-ABC#1';
        Test.startTest();
        Boolean second = Database.insert(again, false).isSuccess();
        List<DeliveryDraftItemController.DraftDTO> rows = DeliveryDraftItemController.getOpenDrafts();
        Id itemId = DeliveryDraftItemController.acceptDraft(d.Id);
        Test.stopTest();
        System.assertEquals(false, second, 'the same message twice');
        System.assertEquals(1, rows.size(), 'makes one draft');
        System.assertEquals('Ask which phone they used', rows[0].nextStep, 'with its next step');
        System.assert(![SELECT DetailsTxt__c FROM WorkItem__c WHERE Id = :itemId].DetailsTxt__c.contains('which phone'),
            'which stays private');
    }
}
