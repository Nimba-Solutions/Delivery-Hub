/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryHoursDraftController and
 *               DeliveryHoursLoadService: suggested hours are private, count
 *               for nothing until accepted, load once, and every line that is
 *               not loaded is named with the reason.
 * @author       Cloud Nimbus LLC
 */
@IsTest
private class DeliveryHoursDraftControllerTest {

    private static final Date DAY = Date.today();

    private static HoursDraft__c draft(Id itemId, Decimal hours, String key, String note) {
        return new HoursDraft__c(
            WorkItemLookup__c = itemId, WorkDateDate__c = DAY, HoursNumber__c = hours,
            WorkKeyTxt__c = key, DescriptionTxt__c = note, BasisTxt__c = 'private basis',
            SourceLabelTxt__c = 'Saved changes'
        );
    }

    private static WorkItem__c item() {
        TestDataFactory.defaultVendor();
        return TestDataFactory.createWorkItem(new Map<String, Object>{ 'BriefDescriptionTxt__c' => 'Order form' });
    }

    private static List<Id> ids(List<SObject> rows) {
        List<Id> out = new List<Id>();
        for (SObject row : rows) {
            out.add(row.Id);
        }
        return out;
    }

    private static List<WorkLog__c> logs() {
        return [
            SELECT Id, HoursLoggedNumber__c, StatusPk__c, ApprovedDateTime__c, ApprovedByTxt__c,
                   WorkDescriptionTxt__c, LoadKeyTxt__c, WorkDateDate__c
            FROM WorkLog__c ORDER BY HoursLoggedNumber__c
        ];
    }

    private static String refusalFrom(String action, Id draftId) {
        try {
            if (action == 'list') {
                DeliveryHoursDraftController.getOpenDrafts();
            } else if (action == 'accept') {
                DeliveryHoursDraftController.acceptDrafts(new List<Id>{ draftId }, false);
            } else if (action == 'save') {
                DeliveryHoursDraftController.saveDraft(draftId, null, DAY, 1, 'x');
            } else {
                DeliveryHoursDraftController.rejectDraft(draftId);
            }
        } catch (AuraHandledException e) {
            return 'refused';
        }
        return null;
    }

    /** @description Accepting loads every good line as approved, with who and when. */
    @IsTest
    static void testAcceptLoadsApprovedHours() {
        WorkItem__c wi = item();
        List<HoursDraft__c> drafts = new List<HoursDraft__c>{ draft(wi.Id, 1.5, 'a', 'One'), draft(wi.Id, 3, 'b', 'Two') };
        insert drafts;
        System.assertEquals(0, logs().size(), 'a suggestion is not logged hours');

        Test.startTest();
        DeliveryHoursDraftController.LoadResult r = DeliveryHoursDraftController.acceptDrafts(ids(drafts), false);
        Test.stopTest();

        System.assertEquals(2, r.loadedLines, 'both lines in');
        System.assertEquals(4.5, r.loadedHours, 'hours counted');
        System.assertEquals(0, r.notLoaded.size(), 'nothing left out');
        for (WorkLog__c wl : logs()) {
            System.assertEquals('Approved', wl.StatusPk__c, 'marked approved');
            System.assertNotEquals(null, wl.ApprovedDateTime__c, 'when');
            System.assert(wl.ApprovedByTxt__c.contains(UserInfo.getUserId()), 'who');
        }
        System.assertEquals('One', logs()[0].WorkDescriptionTxt__c, 'the text, never the basis');
        System.assertEquals(0, DeliveryHoursDraftController.getOpenDrafts().rows.size(), 'list is empty');
        System.assertEquals(2, [SELECT COUNT() FROM HoursDraft__c WHERE WorkLogLookup__c != NULL], 'linked to the logs');
        System.assertEquals(1, [SELECT COUNT() FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id], 'one request for both');
    }

    /** @description The same list again adds nothing, even after a held line was loaded by choice. */
    @IsTest
    static void testSameListAgainAddsNothing() {
        WorkItem__c wi = item();
        List<HoursDraft__c> drafts = new List<HoursDraft__c>{ draft(wi.Id, 2, 'a', 'One'), draft(wi.Id, 2, 'b', 'Two') };
        insert drafts;
        DeliveryHoursDraftController.LoadResult first = DeliveryHoursDraftController.acceptDrafts(ids(drafts), false);
        System.assertEquals(1, first.loadedLines, 'the second line looks the same, so it is held');
        System.assertEquals(1, first.notLoaded.size(), 'and named');
        Id heldId = new List<Id>(first.notLoaded.keySet())[0];
        System.assertEquals(1, DeliveryHoursDraftController.acceptDrafts(new List<Id>{ heldId }, true).loadedLines, 'his choice');

        // The drafts are gone and the same list is sent again, in another order.
        delete drafts;
        List<HoursDraft__c> again = new List<HoursDraft__c>{ draft(wi.Id, 2, 'B', 'Two'), draft(wi.Id, 2, 'A', 'One') };
        insert again;
        Test.startTest();
        System.assertEquals('already', DeliveryHoursDraftController.getOpenDrafts().rows[0].status, 'said before pressing');
        DeliveryHoursDraftController.LoadResult second = DeliveryHoursDraftController.acceptDrafts(ids(again), true);
        Test.stopTest();
        System.assertEquals(0, second.loadedLines, 'nothing added');
        System.assertEquals(2, second.alreadyLoaded, 'and it says so');
        System.assertEquals(2, logs().size(), 'still two');
    }

    /** @description The database refuses a second draft for the same work. */
    @IsTest
    static void testSameWorkMakesOneSuggestion() {
        WorkItem__c wi = item();
        insert draft(wi.Id, 2, 'same', 'One');
        Database.SaveResult second = Database.insert(draft(wi.Id, 3, 'SAME', 'Two'), false);
        System.assertEquals(false, second.isSuccess(), 'refused');
        System.assertEquals(StatusCode.DUPLICATE_VALUE, second.getErrors()[0].getStatusCode(), 'as a repeat');
    }

    /** @description Hours typed by hand hold back the same line from a list; rejected hours do not. */
    @IsTest
    static void testLookAlikeIsHeldAndNamed() {
        WorkItem__c wi = item();
        WorkLog__c typed = TestDataFactory.createWorkLog(wi.Id, 2, DAY, new Map<String, Object>{ 'WorkDescriptionTxt__c' => 'By hand' });
        HoursDraft__c d = draft(wi.Id, 2, 'a', 'From the list');
        insert d;
        DeliveryHoursDraftController.DraftDTO row = DeliveryHoursDraftController.getOpenDrafts().rows[0];
        System.assertEquals('held', row.status, 'held');
        System.assert(row.reason.contains('By hand'), 'names what it looks like: ' + row.reason);

        typed.StatusPk__c = 'Rejected';
        update typed;
        Test.startTest();
        System.assertEquals(1, DeliveryHoursDraftController.acceptDrafts(new List<Id>{ d.Id }, false).loadedLines,
            'rejected hours are not in the way');
        Test.stopTest();
    }

    /** @description Bad lines are named and stay; the good one still loads. */
    @IsTest
    static void testBadLinesDoNotStopGoodOnes() {
        WorkItem__c wi = item();
        HoursDraft__c noItem = draft(null, 1, 'a', 'x');
        noItem.ItemHintTxt__c = 'Gift cards';
        HoursDraft__c future = draft(wi.Id, 1, 'd', 'x');
        future.WorkDateDate__c = DAY.addDays(1);
        HoursDraft__c noDay = draft(wi.Id, 1, 'e', 'x');
        noDay.WorkDateDate__c = null;
        List<HoursDraft__c> drafts = new List<HoursDraft__c>{
            noItem, draft(wi.Id, null, 'b', 'x'), draft(wi.Id, 25, 'c', 'x'), future, noDay, draft(wi.Id, -1, 'f', 'x'),
            draft(wi.Id, 4, 'good', 'x')
        };
        insert drafts;
        Test.startTest();
        DeliveryHoursDraftController.LoadResult r = DeliveryHoursDraftController.acceptDrafts(ids(drafts), true);
        DeliveryHoursDraftController.DraftList left = DeliveryHoursDraftController.getOpenDrafts();
        Test.stopTest();
        System.assertEquals(1, r.loadedLines, 'the good one');
        System.assertEquals(6, r.notLoaded.size(), 'the rest named');
        System.assertEquals(6, left.rows.size(), 'and still in the list');
        System.assertEquals(6, left.total, 'counted');
        for (DeliveryHoursDraftController.DraftDTO row : left.rows) {
            System.assert(String.isNotBlank(row.reason), 'with a reason');
            if (row.draftId == noItem.Id) {
                System.assert(row.itemLabel.contains('Gift cards'), 'what the source called it');
            }
        }
    }

    /** @description A closed month is named up front, and a failed line leaves no empty request behind. */
    @IsTest
    static void testLockedMonthLeavesNothingBehind() {
        WorkItem__c wi = item();
        delete [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id];
        upsert new DeliveryHubSettings__c(
            SetupOwnerId = UserInfo.getOrganizationId(), InvoiceHourLockoutDayNumber__c = 0, InvoiceHourLockoutTimeNumber__c = 0);
        HoursDraft__c d = draft(wi.Id, 1, 'a', 'x');
        d.WorkDateDate__c = DAY.toStartOfMonth().addDays(-1);
        insert d;
        Test.startTest();
        DeliveryHoursDraftController.LoadResult r = DeliveryHoursDraftController.acceptDrafts(new List<Id>{ d.Id }, false);
        Test.stopTest();
        System.assert(r.notLoaded.get(d.Id).contains('locked'), 'says why');
        System.assertEquals(0, [SELECT COUNT() FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id], 'no leftover');
        System.assertEquals(0, logs().size(), 'no hours');
    }

    /** @description The cap stops one item's line at save time; its new request goes, the other line stays. */
    @IsTest
    static void testLineRefusedAtSaveIsNamed() {
        WorkItem__c wi = item();
        WorkItem__c capped = TestDataFactory.createWorkItem(new Map<String, Object>{ 'ClientPreApprovedHoursNumber__c' => 1 });
        delete [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :capped.Id];
        upsert new DeliveryHubSettings__c(
            SetupOwnerId = UserInfo.getOrganizationId(), EnforceApprovalCapDateTime__c = Datetime.now());
        List<HoursDraft__c> drafts = new List<HoursDraft__c>{ draft(capped.Id, 5, 'a', 'x'), draft(wi.Id, 2, 'b', 'x') };
        insert drafts;
        Test.startTest();
        DeliveryHoursDraftController.LoadResult r = DeliveryHoursDraftController.acceptDrafts(ids(drafts), false);
        Test.stopTest();
        System.assertEquals(1, r.loadedLines, 'the other item loads');
        System.assert(r.notLoaded.get(drafts[0].Id).contains('cap'), 'names the cap: ' + r.notLoaded);
        System.assertEquals(0, [SELECT COUNT() FROM WorkRequest__c WHERE WorkItemId__c = :capped.Id], 'no leftover request');
    }

    /** @description Going past the approved hours is said before and after, adds up over lines, and stops nothing. */
    @IsTest
    static void testPastApprovedHoursIsSaid() {
        TestDataFactory.defaultVendor();
        WorkItem__c capped = TestDataFactory.createWorkItem(new Map<String, Object>{
            'BriefDescriptionTxt__c' => 'Menu page', 'ClientPreApprovedHoursNumber__c' => 5 });
        WorkItem__c none = TestDataFactory.createWorkItem(new Map<String, Object>{
            'BriefDescriptionTxt__c' => 'Gift cards', 'ClientPreApprovedHoursNumber__c' => null });
        WorkItem__c roomy = TestDataFactory.createWorkItem(new Map<String, Object>{ 'ClientPreApprovedHoursNumber__c' => 40 });
        TestDataFactory.createWorkLog(capped.Id, 1, DAY.addDays(-1), new Map<String, Object>());
        List<HoursDraft__c> drafts = new List<HoursDraft__c>{
            draft(capped.Id, 4, 'a', 'x'), draft(capped.Id, 1.5, 'b', 'x'), draft(none.Id, 1, 'c', 'x'), draft(roomy.Id, 2, 'd', 'x') };
        insert drafts;

        Test.startTest();
        Map<Id, String> warned = new Map<Id, String>();
        for (DeliveryHoursDraftController.DraftDTO row : DeliveryHoursDraftController.getOpenDrafts().rows) {
            System.assertEquals('ready', row.status, 'a warning does not hold a line');
            warned.put(row.draftId, row.warning);
        }
        DeliveryHoursDraftController.LoadResult r = DeliveryHoursDraftController.acceptDrafts(ids(drafts), false);
        Test.stopTest();

        System.assertEquals(null, warned.get(drafts[0].Id), 'exactly at the approved hours is fine');
        System.assertEquals('This takes the item to 6.5 hours used, past the 5 approved.', warned.get(drafts[1].Id), 'lines add up');
        System.assertEquals('No hours are approved for this item yet.', warned.get(drafts[2].Id), 'none approved');
        System.assertEquals(null, warned.get(drafts[3].Id), 'plenty left');
        System.assertEquals(4, r.loadedLines, 'all loaded');
        System.assertEquals(2, r.overApproved.size(), 'two items named: ' + r.overApproved);
        String said = String.join(r.overApproved, ' | ');
        System.assert(said.contains('Menu page: Now at 6.5 hours used, past the 5 approved.'), said);
        System.assert(said.contains('Gift cards: No hours are approved'), said);
    }

    /** @description More than a day's hours is refused while saving, not only while loading. */
    @IsTest
    static void testMoreThanADayIsNotSaved() {
        WorkItem__c wi = item();
        HoursDraft__c d = draft(wi.Id, 2, 'a', 'x');
        insert d;
        Test.startTest();
        String said;
        try {
            DeliveryHoursDraftController.saveDraft(d.Id, wi.Id, DAY, 24.25, 'x');
        } catch (AuraHandledException e) {
            said = 'refused';
        }
        DeliveryHoursDraftController.saveDraft(d.Id, wi.Id, DAY, 24, 'x');
        Test.stopTest();
        System.assertEquals('refused', said, 'over a day');
        System.assertEquals(24, [SELECT HoursNumber__c FROM HoursDraft__c WHERE Id = :d.Id].HoursNumber__c, 'a full day is allowed');
    }

    /** @description Many lines over many items stay inside the platform limits. */
    @IsTest
    static void testLoadsAFullList() {
        TestDataFactory.defaultVendor();
        List<WorkItem__c> items = TestDataFactory.createWorkItems(40, new Map<String, Object>());
        List<HoursDraft__c> drafts = new List<HoursDraft__c>();
        for (Integer i = 0; i < 200; i++) {
            drafts.add(draft(items[Math.mod(i, 40)].Id, 1 + (i / 40), 'k' + i, 'x'));
        }
        insert drafts;
        Test.startTest();
        DeliveryHoursDraftController.LoadResult r = DeliveryHoursDraftController.acceptDrafts(ids(drafts), false);
        Test.stopTest();
        System.assertEquals(200, r.loadedLines, 'all in: ' + r.notLoaded.values());
    }

    /** @description Changing and rejecting; a decided line can't be decided again. */
    @IsTest
    static void testChangeAndReject() {
        WorkItem__c wi = item();
        HoursDraft__c d = draft(null, 1, 'a', 'x');
        insert d;
        Test.startTest();
        DeliveryHoursDraftController.saveDraft(d.Id, wi.Id, DAY, 2.25, 'Pick-up date check');
        DeliveryHoursDraftController.DraftDTO row = DeliveryHoursDraftController.getOpenDrafts().rows[0];
        System.assertEquals('ready', row.status, 'now it can load');
        System.assertEquals('Order form', row.itemLabel, 'item named');
        System.assertEquals(2.25, row.hours, 'new hours');
        DeliveryHoursDraftController.rejectDraft(d.Id);
        Test.stopTest();
        System.assertEquals(0, DeliveryHoursDraftController.getOpenDrafts().rows.size(), 'gone from the list');
        System.assertEquals(0, logs().size(), 'nothing created');
        for (String action : new List<String>{ 'accept', 'save', 'reject' }) {
            System.assertEquals('refused', refusalFrom(action, d.Id), action + ' after a decision');
        }
    }

    /** @description Someone who isn't an admin can't read or decide, and an admin only sees their own. */
    @IsTest
    static void testPrivate() {
        HoursDraft__c d = draft(item().Id, 1, 'a', 'x');
        insert d;
        DeliveryAccessService.adminOverride = false;
        System.assertEquals(false, DeliveryHoursDraftController.canSeeBilling(), 'no tab without the role');
        for (String action : new List<String>{ 'list', 'accept', 'save', 'reject' }) {
            System.assertEquals('refused', refusalFrom(action, d.Id), action + ' without the role');
        }
        DeliveryAccessService.adminOverride = true;
        System.assertEquals(true, DeliveryHoursDraftController.canSeeBilling(), 'tab with the role');
        User other = new User(
            Alias = 'hrsoth', Email = 'hours.other@example.com', LastName = 'Other',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/New_York',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id,
            UserName = 'hours.other.' + System.now().getTime() + '@example.com'
        );
        System.runAs(other) {
            System.assertEquals(0, DeliveryHoursDraftController.getOpenDrafts().rows.size(), 'not theirs');
            System.assertEquals('refused', refusalFrom('accept', d.Id), 'even with the id');
        }
        DeliveryAccessService.adminOverride = null;
        System.assertEquals(0, logs().size(), 'nothing loaded by anyone');
    }
}
