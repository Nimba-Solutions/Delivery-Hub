/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryOfferPanelController: one click makes a whole
 *               offer, anything incomplete is refused and changes nothing, and
 *               the panel reports where the item stands.
 * @author       Cloud Nimbus LLC
 */
@IsTest
@SuppressWarnings('PMD.OperationWithLimitsInLoop') // each change must be refused on its own
private class DeliveryOfferPanelControllerTest {

    private static void settings(Id approverId, Decimal threshold) {
        upsert new DeliveryHubSettings__c(
            SetupOwnerId = UserInfo.getOrganizationId(), ApproverUserIdTxt__c = approverId,
            DiscretionaryThresholdHoursNumber__c = threshold);
    }

    private static User makeUser(String alias) {
        User u = new User(
            Alias = alias, Email = alias + '@example.com', LastName = alias,
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/New_York',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id,
            UserName = alias + System.now().getTime() + '@example.com');
        // Setup records in their own block: mixing them with ordinary records is refused.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
        }
        grant(u, 'DeliveryHubApp');
        return u;
    }

    // The app can assign its permission set to new users by itself (DeliveryUserAutoAssignService).
    private static void grant(User u, String permissionSet) {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            if ([SELECT COUNT() FROM PermissionSetAssignment
                 WHERE AssigneeId = :u.Id AND PermissionSet.Name = :permissionSet] == 0) {
                insert new PermissionSetAssignment(AssigneeId = u.Id,
                    PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = :permissionSet LIMIT 1].Id);
            }
        }
    }

    private static WorkItem__c item() {
        return TestDataFactory.createWorkItem(new Map<String, Object>{ 'StageNamePk__c' => 'Ready for Sizing' });
    }

    private static String refusalOf(Id itemId, Decimal hours, Id approverId) {
        try {
            DeliveryOfferPanelController.sendOffer(itemId, hours, approverId);
            return null;
        } catch (AuraHandledException e) {
            return 'refused';
        }
    }

    /**
     * @description One click: hours, approver, request and stage are all set,
     *              and the offer reaches that approver's list.
     */
    @IsTest
    static void testSendDoesTheWholeOffer() {
        User approver = makeUser('ofrappr');
        settings(approver.Id, null);
        WorkItem__c wi = item();
        Test.startTest();
        Boolean auto = DeliveryOfferPanelController.sendOffer(wi.Id, 6, approver.Id);
        Test.stopTest();

        System.assertEquals(false, auto, 'waits for a person');
        wi = [SELECT StageNamePk__c, EstimatedHoursNumber__c FROM WorkItem__c WHERE Id = :wi.Id];
        System.assertEquals('Ready for Final Approval', wi.StageNamePk__c, 'stage moved');
        System.assertEquals(6, wi.EstimatedHoursNumber__c, 'estimate matches the offer');
        System.runAs(approver) {
            System.assertEquals(1, DeliveryWorkApprovalService.getPendingForApprover(null).size(), 'in their list');
        }
        DeliveryOfferPanelController.OfferDTO dto = DeliveryOfferPanelController.getOffer(wi.Id);
        System.assertEquals('waiting', dto.state, 'panel says waiting');
        System.assertEquals(6, dto.waitingHours, 'for six hours');
        System.assertEquals('ofrappr', dto.waitingFor, 'names who');
    }

    /**
     * @description No hours, no approver or an inactive approver: refused, and
     *              neither the item nor any request changes.
     */
    @IsTest
    static void testIncompleteOfferChangesNothing() {
        User approver = makeUser('ofrgone');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            update new User(Id = approver.Id, IsActive = false);
        }
        settings(null, null);
        WorkItem__c wi = item();
        Test.startTest();
        System.assertNotEquals(null, refusalOf(wi.Id, null, UserInfo.getUserId()), 'no hours');
        System.assertNotEquals(null, refusalOf(wi.Id, 0, UserInfo.getUserId()), 'zero hours');
        System.assertNotEquals(null, refusalOf(wi.Id, 5, null), 'no approver');
        System.assertNotEquals(null, refusalOf(wi.Id, 5, approver.Id), 'inactive approver');
        Test.stopTest();
        System.assertEquals('Ready for Sizing',
            [SELECT StageNamePk__c FROM WorkItem__c WHERE Id = :wi.Id].StageNamePk__c, 'stage untouched');
        System.assertEquals(0,
            [SELECT COUNT() FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id AND StatusPk__c = 'Offer Sent'],
            'nothing sent');
        System.assertEquals('not_sent', DeliveryOfferPanelController.getOffer(wi.Id).state, 'panel says not sent');
    }

    /**
     * @description A second send is refused while one is waiting, and once
     *              hours are approved.
     */
    @IsTest
    static void testNoSecondOffer() {
        settings(UserInfo.getUserId(), null);
        WorkItem__c wi = item();
        Test.startTest();
        DeliveryOfferPanelController.sendOffer(wi.Id, 4, UserInfo.getUserId());
        System.assertNotEquals(null, refusalOf(wi.Id, 4, UserInfo.getUserId()), 'already waiting');
        Id requestId = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id AND StatusPk__c = 'Offer Sent'].Id;
        DeliveryWorkApprovalService.approve(requestId, 4, 'fine');
        System.assertNotEquals(null, refusalOf(wi.Id, 4, UserInfo.getUserId()), 'already approved');
        Test.stopTest();
        DeliveryOfferPanelController.OfferDTO dto = DeliveryOfferPanelController.getOffer(wi.Id);
        System.assertEquals('approved', dto.state, 'panel says approved');
        System.assertEquals(4, dto.approvedHours, 'with the hours');
    }

    /**
     * @description A declined offer shows why and can be sent again.
     */
    @IsTest
    static void testDeclinedCanBeSentAgain() {
        settings(UserInfo.getUserId(), null);
        WorkItem__c wi = item();
        Test.startTest();
        DeliveryOfferPanelController.sendOffer(wi.Id, 4, UserInfo.getUserId());
        DeliveryWorkApprovalService.decline(
            [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id AND StatusPk__c = 'Offer Sent'].Id, 'Too many');
        DeliveryOfferPanelController.OfferDTO dto = DeliveryOfferPanelController.getOffer(wi.Id);
        System.assertEquals('declined', dto.state, 'panel says declined');
        System.assertEquals('Too many', dto.declineReason, 'and why');
        DeliveryOfferPanelController.sendOffer(wi.Id, 2, UserInfo.getUserId());
        Test.stopTest();
        System.assertEquals(2, DeliveryOfferPanelController.getOffer(wi.Id).waitingHours, 'the new offer waits');
    }

    /**
     * @description Small offers inside the approver's standing allowance are
     *              approved at once, and the sender is told.
     */
    @IsTest
    static void testAutomaticApprovalIsReported() {
        settings(UserInfo.getUserId(), 5);
        WorkItem__c wi = item();
        Test.startTest();
        System.assertEquals(true, DeliveryOfferPanelController.sendOffer(wi.Id, 3, UserInfo.getUserId()), 'reported');
        Test.stopTest();
        System.assertEquals('approved', DeliveryOfferPanelController.getOffer(wi.Id).state, 'approved');
    }

    /**
     * @description The standing allowance belongs to the default approver. A
     *              small offer to someone else waits for that person.
     */
    @IsTest
    static void testAllowanceDoesNotSpeakForSomeoneElse() {
        User other = makeUser('ofrothr');
        settings(UserInfo.getUserId(), 5);
        WorkItem__c wi = item();
        Test.startTest();
        System.assertEquals(false, DeliveryOfferPanelController.sendOffer(wi.Id, 3, other.Id), 'not automatic');
        Test.stopTest();
        System.assertEquals('waiting', DeliveryOfferPanelController.getOffer(wi.Id).state, 'waits for them');
    }

    /**
     * @description An offer can't go to someone who could not open the list.
     */
    @IsTest
    static void testApproverMustReachTheList() {
        User outsider = makeUser('ofrnone');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            delete [SELECT Id FROM PermissionSetAssignment
                    WHERE AssigneeId = :outsider.Id AND PermissionSet.Name = 'DeliveryHubApp'];
        }
        settings(UserInfo.getUserId(), null);
        WorkItem__c wi = item();
        Test.startTest();
        System.assertNotEquals(null, refusalOf(wi.Id, 3, outsider.Id), 'refused');
        for (DeliveryOfferPanelController.ApproverDTO a : DeliveryOfferPanelController.getOffer(wi.Id).approvers) {
            System.assertNotEquals(outsider.Id, a.value, 'and not offered as a choice');
        }
        Test.stopTest();
    }

    /**
     * @description Only the person running the work can send. The approver and
     *              ordinary app users are refused by the server.
     */
    @IsTest
    static void testOnlyTheRunnerCanSend() {
        User approver = makeUser('ofrself');
        User client = makeUser('ofrclnt');
        User runner = makeUser('ofrrunr');
        grant(runner, 'DeliveryHubAdmin_App');
        settings(approver.Id, null);
        WorkItem__c wi = item();
        Test.startTest();
        System.runAs(approver) {
            System.assertEquals(false, DeliveryOfferPanelController.getOffer(wi.Id).canSend, 'no button');
            System.assertNotEquals(null, refusalOf(wi.Id, 4, approver.Id), 'and refused');
        }
        System.runAs(client) {
            System.assertEquals(false, DeliveryOfferPanelController.getOffer(wi.Id).canSend, 'no button either');
            System.assertNotEquals(null, refusalOf(wi.Id, 4, approver.Id), 'refused by the server');
        }
        System.runAs(runner) {
            System.assertEquals(null, refusalOf(wi.Id, 4, approver.Id), 'the person running the work can');
        }
        Test.stopTest();
    }

    /**
     * @description The client has the app, so they can open and edit requests.
     *              None of the ways round the button work, and answering the
     *              offer in the list still does.
     */
    @IsTest
    static void testClientCannotGoRoundTheButton() {
        User client = makeUser('ofrgate');
        settings(client.Id, null);
        WorkItem__c wi = item();
        WorkItem__c other = item();
        DeliveryOfferPanelController.sendOffer(wi.Id, 6, client.Id);
        WorkRequest__c req = [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id AND StatusPk__c = 'Offer Sent'];
        WorkRequest__c draft = TestDataFactory.createWorkRequest(other.Id, new Map<String, Object>{ 'StatusPk__c' => 'Draft', 'QuotedHoursNumber__c' => 5 });

        Test.startTest();
        System.runAs(client) {
            for (WorkRequest__c change : new List<WorkRequest__c>{
                new WorkRequest__c(Id = req.Id, QuotedHoursNumber__c = 1),
                new WorkRequest__c(Id = req.Id, ApproverUserLookup__c = UserInfo.getUserId(), PreApprovedHoursNumber__c = 50),
                new WorkRequest__c(Id = req.Id, StatusPk__c = 'Accepted'),
                new WorkRequest__c(Id = draft.Id, StatusPk__c = 'Offer Sent'),
                new WorkRequest__c(Id = draft.Id, StatusPk__c = 'Accepted'),
                new WorkRequest__c(Id = draft.Id, StatusPk__c = 'In Progress'),
                new WorkRequest__c(Id = draft.Id, StatusPk__c = 'Completed'),
                new WorkRequest__c(Id = draft.Id, StatusPk__c = 'Budget Hold'),
                new WorkRequest__c(Id = draft.Id, QuotedHoursNumber__c = null),
                new WorkRequest__c(Id = draft.Id, QuotedHoursNumber__c = 0),
                new WorkRequest__c(Id = draft.Id, ApproverUserLookup__c = UserInfo.getUserId()),
                new WorkRequest__c(Id = req.Id, HourlyRateCurrency__c = 1)
            }) {
                System.assert(!Database.update(change, false, AccessLevel.SYSTEM_MODE).isSuccess(), 'refused: ' + change);
            }
            System.assert(!Database.insert(new WorkRequest__c(WorkItemId__c = other.Id, StatusPk__c = 'Offer Sent',
                QuotedHoursNumber__c = 5), false, AccessLevel.SYSTEM_MODE).isSuccess(), 'no new offer');
            System.assert(!Database.insert(new WorkRequest__c(WorkItemId__c = other.Id, StatusPk__c = 'Draft',
                ApproverUserLookup__c = [SELECT Id FROM User WHERE IsActive = TRUE AND Id != :client.Id LIMIT 1].Id),
                false, AccessLevel.SYSTEM_MODE).isSuccess(), 'no approver of their own choice');
            System.assertEquals(0, DeliveryTriageController.acknowledgeUnapprovedHours(
                new List<Id>{ draft.Id }).succeededCount, 'no hours, nothing to approve');
            System.assert(isRefused(other.Id, draft.Id), 'neither server call works');
            DeliveryWorkApprovalService.approve(req.Id, null, null);
        }
        Test.stopTest();
        req = [SELECT StatusPk__c, QuotedHoursNumber__c, PreApprovedHoursNumber__c FROM WorkRequest__c WHERE Id = :req.Id];
        System.assertEquals('Accepted', req.StatusPk__c, 'the approver can still answer');
        System.assertEquals(6, req.PreApprovedHoursNumber__c, 'at the hours that were offered');
        System.assertEquals('Draft', [SELECT StatusPk__c FROM WorkRequest__c WHERE Id = :draft.Id].StatusPk__c, 'still a draft');
        System.runAs(client) {
            System.assert(!Database.update(new WorkRequest__c(Id = req.Id, QuotedHoursNumber__c = 19), false,
                AccessLevel.SYSTEM_MODE).isSuccess(), 'an approved quote stays as approved');
            update new WorkRequest__c(Id = draft.Id, QuotedHoursNumber__c = 7);
            update new WorkRequest__c(Id = req.Id, StatusPk__c = 'Budget Hold');
            System.assert(!Database.update(new WorkRequest__c(Id = req.Id, QuotedHoursNumber__c = 25), false,
                AccessLevel.SYSTEM_MODE).isSuccess(), 'nor while it is on Budget Hold');
        }
        System.assertEquals('Budget Hold', [SELECT StatusPk__c FROM WorkRequest__c WHERE Id = :req.Id].StatusPk__c,
            'approved work can still go over its hours, whoever logs them');
    }

    private static Boolean isRefused(Id itemId, Id draftId) {
        Integer refusals = 0;
        try {
            DeliveryWorkApprovalService.requestIncrease(itemId, 5, 'more');
        } catch (AuraHandledException e) {
            refusals++;
        }
        try {
            DeliveryRequestManagerController.sendRequestToVendor(draftId);
        } catch (AuraHandledException e) {
            refusals++;
        }
        return refusals == 2;
    }

    /**
     * @description Even an admin editing the record can't send an offer to
     *              nobody, or take the approver off one that waits. With a
     *              default approver set, that person is filled in.
     */
    @IsTest
    static void testNoOfferWithoutSomeoneToAnswer() {
        settings(null, null);
        WorkRequest__c draft = TestDataFactory.createWorkRequest(item().Id, new Map<String, Object>{ 'StatusPk__c' => 'Draft' });
        WorkRequest__c waiting = TestDataFactory.createWorkRequest(item().Id, new Map<String, Object>{ 'StatusPk__c' => 'Offer Sent' });
        Test.startTest();
        System.assert(!Database.update(new WorkRequest__c(Id = draft.Id, StatusPk__c = 'Offer Sent'), false).isSuccess(), 'not sent');
        System.assert(!Database.update(new WorkRequest__c(Id = waiting.Id, ApproverUserLookup__c = null), false).isSuccess(), 'approver kept');
        DeliveryHubSettings__c s = DeliveryHubSettings__c.getOrgDefaults();
        s.ApproverUserIdTxt__c = UserInfo.getUserId();
        update s;
        update new WorkRequest__c(Id = draft.Id, StatusPk__c = 'Offer Sent');
        Test.stopTest();
        System.assertEquals(UserInfo.getUserId(),
            [SELECT ApproverUserLookup__c FROM WorkRequest__c WHERE Id = :draft.Id].ApproverUserLookup__c, 'default filled in');
    }

    /**
     * @description "Accept This Quote" on an offer is the same as approving it
     *              in the list, and only the approver can do it.
     */
    @IsTest
    static void testAcceptQuoteFollowsTheSameRules() {
        User approver = makeUser('ofrquot');
        User other = makeUser('ofrothr');
        settings(approver.Id, null);
        WorkItem__c wi = item();
        DeliveryOfferPanelController.sendOffer(wi.Id, 6, approver.Id);
        Id requestId = waitingOn(wi.Id).Id;
        Boolean refused = false;
        Test.startTest();
        System.runAs(other) {
            try {
                DeliveryWorkItemQuotesController.acceptQuote(requestId, wi.Id);
            } catch (AuraHandledException e) {
                refused = true;
            }
        }
        System.runAs(approver) {
            DeliveryWorkItemQuotesController.acceptQuote(requestId, wi.Id);
        }
        Test.stopTest();
        System.assert(refused, 'not for others');
        wi = [SELECT StageNamePk__c, ClientPreApprovedHoursNumber__c FROM WorkItem__c WHERE Id = :wi.Id];
        System.assertEquals(6, wi.ClientPreApprovedHoursNumber__c, 'hours approved');
        System.assertEquals('Ready for Development', wi.StageNamePk__c, 'and the item moves');
    }

    /**
     * @description One press offers every step that has hours and no answer yet,
     *              each at its own estimate, and leaves the others alone.
     */
    @IsTest
    static void testSendsAWholeProject() {
        User approver = makeUser('ofrproj');
        settings(approver.Id, null);
        WorkItem__c project = item();
        List<WorkItem__c> steps = new List<WorkItem__c>();
        for (Decimal hours : new List<Decimal>{ 6, 12, null, 4, 5, 8 }) {
            steps.add(new WorkItem__c(BriefDescriptionTxt__c = 'Step ' + steps.size(), ParentWorkItemLookup__c = project.Id,
                StageNamePk__c = 'Ready for Sizing', EstimatedHoursNumber__c = hours, SortOrderNumber__c = steps.size()));
        }
        steps[4].StageNamePk__c = 'Done';
        insert steps;
        DeliveryOfferPanelController.sendOffer(steps[3].Id, 4, approver.Id);
        DeliveryOfferPanelController.sendOffer(steps[5].Id, 8, approver.Id);
        System.runAs(approver) {
            DeliveryWorkApprovalService.decline(waitingOn(steps[5].Id).Id, 'Too much');
        }

        DeliveryOfferPanelController.ProjectDTO before = DeliveryOfferPanelController.getOffer(project.Id).project;
        System.assertEquals(5, before.steps, 'finished work is not counted');
        System.assertEquals(2, before.ready, 'two can go');
        System.assertEquals(18, before.readyHours, 'their hours');
        System.assertEquals(1, before.waiting, 'one already waits');
        System.assertEquals(1, before.declined, 'one was declined');
        System.assertEquals(new List<String>{ 'Step 2' }, before.withoutHours, 'and one has no hours');
        System.assertEquals(null, DeliveryOfferPanelController.getOffer(steps[0].Id).project, 'a step is not a project');

        System.assert(projectRefused(project.Id, null, 2), 'someone has to answer');
        System.assert(projectRefused(project.Id, approver.Id, 3), 'not what they saw');
        System.assert(projectRefused(steps[0].Id, approver.Id, 1), 'nothing under it');
        System.runAs(approver) {
            System.assert(projectRefused(project.Id, approver.Id, 2), 'not for the client');
        }
        Test.startTest();
        System.assertEquals(2, DeliveryOfferPanelController.sendProject(project.Id, approver.Id, 2), 'both wait');
        Test.stopTest();
        System.assertEquals(12, waitingOn(steps[1].Id).QuotedHoursNumber__c, 'at its own estimate');
        DeliveryOfferPanelController.ProjectDTO after = DeliveryOfferPanelController.getOffer(project.Id).project;
        System.assertEquals(3, after.waiting, 'three wait now');
        System.assertEquals(0, after.ready, 'nothing left to send');
        System.assertEquals(1, after.declined, 'the declined one was not sent again');
        System.assertEquals(0, [SELECT COUNT() FROM WorkRequest__c WHERE WorkItemId__c = :project.Id], 'no offer on the project itself');
    }

    private static Boolean projectRefused(Id projectId, Id approverId, Integer expected) {
        try {
            DeliveryOfferPanelController.sendProject(projectId, approverId, expected);
            return false;
        } catch (AuraHandledException e) {
            return true;
        }
    }

    private static Boolean acceptRefused(Id requestId, Id itemId) {
        try {
            DeliveryWorkItemQuotesController.acceptQuote(requestId, itemId);
            return false;
        } catch (AuraHandledException e) {
            return true;
        }
    }

    /**
     * @description The approver can't accept a quote that was never sent, whatever
     *              its status, and sees no button for it. A quote from another item
     *              is refused for everyone and changes nothing. An admin may still
     *              pick between bids.
     */
    @IsTest
    static void testOnlySentQuotesCanBeAccepted() {
        User approver = makeUser('ofrdrft');
        settings(approver.Id, null);
        WorkItem__c wi = item();
        WorkItem__c elsewhere = item();
        List<WorkRequest__c> bids = new List<WorkRequest__c>();
        for (String status : new List<String>{ 'Draft', 'Open for Bids', 'Inactive' }) {
            bids.add(new WorkRequest__c(WorkItemId__c = wi.Id, QuotedHoursNumber__c = 5, StatusPk__c = status));
        }
        insert bids;
        DeliveryHubSettings__c s = DeliveryHubSettings__c.getOrgDefaults();
        s.EnableUnapprovedHoursFlagDateTime__c = Datetime.now().addDays(-1);
        update s;
        insert new WorkLog__c(RequestId__c = bids[0].Id, WorkItemLookup__c = wi.Id, HoursLoggedNumber__c = 0.25,
            WorkDateDate__c = Date.today());
        Test.startTest();
        System.runAs(approver) {
            System.assertEquals(0, DeliveryTriageController.acknowledgeUnapprovedHours(
                new List<Id>{ bids[0].Id }).succeededCount, 'a few hours do not accept the whole quote');
            System.assert(!Database.update(new WorkItem__c(Id = wi.Id, ClientPreApprovedHoursNumber__c = 40),
                false, AccessLevel.SYSTEM_MODE).isSuccess(), 'approved hours are not typed in');
            System.assert(!Database.insert(new WorkItem__c(BriefDescriptionTxt__c = 'New', ClientPreApprovedHoursNumber__c = 40),
                false, AccessLevel.SYSTEM_MODE).isSuccess(), 'nor on a new item');
            update new WorkItem__c(Id = wi.Id, BriefDescriptionTxt__c = 'Other edits still work');
            for (WorkRequest__c bid : bids) {
                System.assert(acceptRefused(bid.Id, wi.Id), bid.StatusPk__c + ' was never sent');
            }
            for (DeliveryWorkItemQuotesController.QuoteRow row : DeliveryWorkItemQuotesController.getQuotes(wi.Id)) {
                System.assertEquals(false, row.canAccept, 'no button on ' + row.status);
            }
        }
        System.assert(acceptRefused(bids[0].Id, elsewhere.Id), 'wrong item');
        System.assertEquals(1, [SELECT COUNT() FROM WorkRequest__c
            WHERE WorkItemId__c = :wi.Id AND StatusPk__c = 'Open for Bids'], 'nothing changed');
        DeliveryWorkItemQuotesController.acceptQuote(bids[1].Id, wi.Id);
        Test.stopTest();
        System.assertEquals('Accepted', [SELECT StatusPk__c FROM WorkRequest__c WHERE Id = :bids[1].Id].StatusPk__c,
            'the person running the work can pick a bid');
    }

    /**
     * @description "Not now" is reported as its own answer, not as a decline.
     */
    @IsTest
    static void testBacklogIsNotADecline() {
        settings(UserInfo.getUserId(), null);
        WorkItem__c wi = item();
        Test.startTest();
        DeliveryOfferPanelController.sendOffer(wi.Id, 4, UserInfo.getUserId());
        DeliveryWorkApprovalService.sendToBacklog(
            [SELECT Id FROM WorkRequest__c WHERE WorkItemId__c = :wi.Id AND StatusPk__c = 'Offer Sent'].Id, null);
        Test.stopTest();
        System.assertEquals(true, DeliveryOfferPanelController.getOffer(wi.Id).deferred, 'not now');
    }

    private static WorkItem__c underWay() {
        return TestDataFactory.createWorkItem(new Map<String, Object>{
            'StageNamePk__c' => 'In Development', 'EstimatedHoursNumber__c' => 10, 'ClientPreApprovedHoursNumber__c' => 10 });
    }

    private static Boolean askRefused(Id itemId, Decimal hours, String reason) {
        try {
            DeliveryOfferPanelController.askForMore(itemId, hours, reason);
            return false;
        } catch (AuraHandledException e) {
            return true;
        }
    }

    private static WorkRequest__c waitingOn(Id itemId) {
        return [SELECT Id, QuotedHoursNumber__c, RequestReasonTxt__c FROM WorkRequest__c
                WHERE WorkItemId__c = :itemId AND StatusPk__c = 'Offer Sent'];
    }

    /**
     * @description The ask reaches the approver with its reason and the hours
     *              it adds to. A second ask is refused while one waits.
     */
    @IsTest
    static void testAskForMoreHours() {
        settings(UserInfo.getUserId(), 20);
        WorkItem__c wi = underWay();
        Test.startTest();
        System.assert(askRefused(wi.Id, null, 'why'), 'no hours');
        System.assert(askRefused(wi.Id, 4, ' '), 'no reason');
        System.assert(askRefused(item().Id, 4, 'why'), 'nothing approved yet');
        DeliveryOfferPanelController.askForMore(wi.Id, 4, 'Print version too');
        System.assert(askRefused(wi.Id, 2, 'again'), 'one at a time');
        Test.stopTest();
        System.assertEquals('Print version too', waitingOn(wi.Id).RequestReasonTxt__c, 'reason kept');
        DeliveryOfferPanelController.OfferDTO dto = DeliveryOfferPanelController.getOffer(wi.Id);
        System.assertEquals('waiting', dto.state, 'even under the allowance, extra hours wait');
        System.assertEquals(true, dto.waitingIsExtra, 'and the panel says they are extra');
        DeliveryWorkApprovalService.PendingApprovalDTO row = DeliveryWorkApprovalService.getPendingForApprover(null)[0];
        System.assertEquals('Print version too', row.requestReason, 'the approver reads why');
        System.assertEquals(10, row.approvedHours, 'and what it adds to');
    }

    /**
     * @description Turning the extra down leaves the approved hours and the
     *              work alone, and the panel says why. Asking again works.
     */
    @IsTest
    static void testDecliningTheExtraChangesNothingElse() {
        settings(UserInfo.getUserId(), null);
        WorkItem__c wi = underWay();
        Test.startTest();
        DeliveryOfferPanelController.askForMore(wi.Id, 4, 'Print version too');
        DeliveryWorkApprovalService.decline(waitingOn(wi.Id).Id, 'Keep it online only');
        Test.stopTest();
        wi = [SELECT StageNamePk__c, ClientPreApprovedHoursNumber__c, ClientIntentionPk__c FROM WorkItem__c WHERE Id = :wi.Id];
        System.assertEquals('In Development', wi.StageNamePk__c, 'still being worked on');
        System.assertEquals(10, wi.ClientPreApprovedHoursNumber__c, 'approved hours kept');
        System.assertNotEquals('On Hold', wi.ClientIntentionPk__c, 'not put on hold');
        DeliveryOfferPanelController.OfferDTO dto = DeliveryOfferPanelController.getOffer(wi.Id);
        System.assertEquals('approved', dto.state, 'the original approval stands');
        System.assertEquals('Keep it online only', dto.extraDeclinedReason, 'and the panel says why');
        System.assertEquals(false, askRefused(wi.Id, 2, 'Smaller ask'), 'can ask again');
    }

    /**
     * @description Going over puts the original request on Budget Hold. It
     *              stays there while the hours still fall short, and is an
     *              approved request again once they cover the work.
     */
    @IsTest
    static void testEnoughExtraHoursLiftTheBudgetHold() {
        settings(UserInfo.getUserId(), null);
        WorkItem__c wi = underWay();
        WorkRequest__c original = TestDataFactory.createWorkRequest(wi.Id, new Map<String, Object>{
            'StatusPk__c' => 'Accepted', 'QuotedHoursNumber__c' => 10 });
        insert new WorkLog__c(WorkItemLookup__c = wi.Id, RequestId__c = original.Id,
            HoursLoggedNumber__c = 12.5, WorkDateDate__c = Date.today());
        Test.startTest();
        String over = statusOf(original.Id);
        DeliveryOfferPanelController.askForMore(wi.Id, 1, 'Part of it');
        DeliveryWorkApprovalService.approve(waitingOn(wi.Id).Id, null, null);
        String stillOver = statusOf(original.Id);
        DeliveryOfferPanelController.askForMore(wi.Id, 2, 'The rest');
        DeliveryWorkApprovalService.approve(waitingOn(wi.Id).Id, null, null);
        Test.stopTest();
        System.assertEquals('Budget Hold', over, 'flagged when the hours went over');
        System.assertEquals('Budget Hold', stillOver, '11 of 12.5 is still over');
        System.assertEquals('Accepted', statusOf(original.Id), '13 covers it');
    }

    private static String statusOf(Id requestId) {
        return [SELECT StatusPk__c FROM WorkRequest__c WHERE Id = :requestId].StatusPk__c;
    }

    /**
     * @description The check before an approval counts approved hours for an
     *              extra ask, and is quiet when the hours just cover the work.
     */
    @IsTest
    static void testShortfallsAreFoundBeforeApproving() {
        settings(UserInfo.getUserId(), null);
        WorkItem__c wi = underWay();
        WorkRequest__c original = TestDataFactory.createWorkRequest(wi.Id, new Map<String, Object>{
            'StatusPk__c' => 'Accepted', 'QuotedHoursNumber__c' => 10 });
        insert new WorkLog__c(WorkItemLookup__c = wi.Id, RequestId__c = original.Id,
            HoursLoggedNumber__c = 12.5, WorkDateDate__c = Date.today());
        DeliveryOfferPanelController.askForMore(wi.Id, 2, 'More');
        List<Id> ask = new List<Id>{ waitingOn(wi.Id).Id };
        Test.startTest();
        List<DeliveryApprovalCheckController.ShortfallDTO> quoted = DeliveryApprovalCheckController.findShortfalls(ask, null);
        List<DeliveryApprovalCheckController.ShortfallDTO> enough = DeliveryApprovalCheckController.findShortfalls(ask, 2.5);
        Test.stopTest();
        System.assertEquals(1, quoted.size(), '10 + 2 is less than 12.5');
        System.assertEquals(0.5, quoted[0].overHours, 'by half an hour');
        System.assertEquals(true, quoted[0].isExtra, 'on top of approved hours');
        System.assertEquals(0, enough.size(), 'exactly covered is not over');
    }
}
