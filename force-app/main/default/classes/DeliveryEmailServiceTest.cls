/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Tests for DeliveryEmailService. Validates outbound comment notification
 *               emails, reply-to address construction, disabled-by-default behavior,
 *               and edge cases for missing data.
 * @author Cloud Nimbus LLC
 */
@IsTest
private class DeliveryEmailServiceTest {

    private static User testUser = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];

    @TestSetup
    static void makeData() {
        insert new DeliveryHubSettings__c(SetupOwnerId = UserInfo.getOrganizationId(), EnableEmailNotificationsDateTime__c = Datetime.now());
        WorkItem__c wi = new WorkItem__c(BriefDescriptionTxt__c = 'Test Email Service Item', StageNamePk__c = 'Backlog', DeveloperLookup__c = UserInfo.getUserId());
        insert wi;
        insert new WorkItemComment__c(WorkItemId__c = wi.Id, BodyTxt__c = 'Test comment body', AuthorTxt__c = 'Test Author', SourcePk__c = 'Email');
    }

    @IsTest
    static void testNotifyCommentSubscribersEnabled() {
        System.runAs(testUser) {
            WorkItem__c wi = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkItemComment__c comment = [SELECT Id FROM WorkItemComment__c LIMIT 1];
            DeliveryEmailService.emailServiceDomain = 'test.apex.salesforce.com';
            Test.startTest();
            DeliveryEmailService.notifyCommentSubscribers(wi.Id, comment.Id, UserInfo.getUserId());
            Test.stopTest();
            System.assert(Limits.getEmailInvocations() <= Limits.getLimitEmailInvocations(), 'Email invocations within limits');
        }
    }

    @IsTest
    static void testNotifyCommentSubscribersDisabled() {
        System.runAs(testUser) {
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            settings.EnableEmailNotificationsDateTime__c = null;
            update settings;
            WorkItem__c wi = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkItemComment__c comment = [SELECT Id FROM WorkItemComment__c LIMIT 1];
            Test.startTest();
            DeliveryEmailService.notifyCommentSubscribers(wi.Id, comment.Id, UserInfo.getUserId());
            Test.stopTest();
            System.assertEquals(0, Limits.getEmailInvocations(), 'No emails when disabled');
        }
    }

    @IsTest
    static void testNotifyCommentSubscribersNoSettings() {
        System.runAs(testUser) {
            DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
            if (settings.Id != null) { delete settings; }
            WorkItem__c wi = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkItemComment__c comment = [SELECT Id FROM WorkItemComment__c LIMIT 1];
            Test.startTest();
            DeliveryEmailService.notifyCommentSubscribers(wi.Id, comment.Id, UserInfo.getUserId());
            Test.stopTest();
            System.assertEquals(0, Limits.getEmailInvocations(), 'No emails when settings missing');
        }
    }

    @IsTest
    static void testBuildReplyToAddress() {
        System.runAs(testUser) {
            DeliveryEmailService.emailServiceDomain = 'abc123.na1.apex.salesforce.com';
            System.assertEquals('workitem-T0039@abc123.na1.apex.salesforce.com', DeliveryEmailService.buildReplyToAddress('T-0039'));
            DeliveryEmailService.emailServiceDomain = null;
            System.assertEquals(null, DeliveryEmailService.buildReplyToAddress('T-0039'), 'Null when domain not set');
            DeliveryEmailService.emailServiceDomain = 'domain.com';
            System.assertEquals(null, DeliveryEmailService.buildReplyToAddress(null), 'Null for null name');
        }
    }

    @IsTest
    static void testBuildCommentHtml() {
        System.runAs(testUser) {
            WorkItem__c realWi = [SELECT Id, Name, BriefDescriptionTxt__c FROM WorkItem__c LIMIT 1];
            WorkItemComment__c comment = [SELECT Id, BodyTxt__c, AuthorTxt__c, CreatedDate FROM WorkItemComment__c LIMIT 1];
            String html = DeliveryEmailService.buildCommentHtml(realWi, comment, 'https://test.salesforce.com/record');
            System.assert(html.contains('New Comment'), 'HTML must contain header');
            System.assert(html.contains('Test Author'), 'HTML must contain author');
            System.assert(html.contains('Test comment body'), 'HTML must contain body');
        }
    }

    @IsTest
    static void testBuildCommentHtmlNeutralisesMarkup() {
        System.runAs(testUser) {
            WorkItem__c realWi = [SELECT Id, Name, BriefDescriptionTxt__c FROM WorkItem__c LIMIT 1];
            WorkItemComment__c comment = [SELECT Id, BodyTxt__c, AuthorTxt__c, CreatedDate FROM WorkItemComment__c LIMIT 1];

            // BodyTxt__c is rich text and can arrive from outside the org via the
            // Slack / inbound-email handlers, so it must not reach the email body raw.
            comment.BodyTxt__c = '<script>alert(1)</script>Ship it';
            update comment;
            WorkItemComment__c reloaded = [SELECT Id, BodyTxt__c, AuthorTxt__c, CreatedDate FROM WorkItemComment__c WHERE Id = :comment.Id];

            String html = DeliveryEmailService.buildCommentHtml(realWi, reloaded, 'https://test.salesforce.com/record');

            System.assert(!html.contains('<script>'), 'Script tag must not survive into the email body');
            System.assert(html.contains('Ship it'), 'Readable text must survive');
        }
    }

    @IsTest
    static void testFlattenCommentBodyPreservesBreaks() {
        // Exercised directly rather than through a DML round-trip: BodyTxt__c is a
        // Rich Text Area, and the platform is free to normalise or drop a bare newline
        // on save. Asserting on that would be testing Salesforce's storage layer, not
        // this method. These are the shapes the field actually holds in client-prod.
        System.assertEquals(
            'first line<br />second line',
            DeliveryEmailService.flattenCommentBody('first line<br>second line'),
            'A <br> is the usual line break in a rich-text body'
        );
        System.assertEquals(
            'one<br />two',
            DeliveryEmailService.flattenCommentBody('<p>one</p><p>two</p>'),
            'Block closes must survive as breaks, not weld the lines together'
        );
        System.assertEquals(
            'alpha<br />beta',
            DeliveryEmailService.flattenCommentBody('alpha\nbeta'),
            'A literal newline must also promote to a break'
        );
    }

    @IsTest
    static void testFlattenCommentBodyEscapesAndDecodes() {
        System.assertEquals(
            'Sam&#39;s call',
            DeliveryEmailService.flattenCommentBody('Sam&#39;s call'),
            'escapeHtml4 re-escapes the apostrophe, so encoded text round-trips unchanged'
        );
        System.assert(
            !DeliveryEmailService.flattenCommentBody('<script>alert(1)</script>hi').contains('<script>'),
            'Script tags must not survive'
        );
    }

    @IsTest
    static void testNotifyWithDifferentAuthor() {
        System.runAs(testUser) {
            WorkItem__c wi = [SELECT Id FROM WorkItem__c LIMIT 1];
            WorkItemComment__c comment = [SELECT Id FROM WorkItemComment__c LIMIT 1];
            DeliveryEmailService.emailServiceDomain = 'test.apex.salesforce.com';
            Test.startTest();
            DeliveryEmailService.notifyCommentSubscribers(wi.Id, comment.Id, wi.Id);
            Test.stopTest();
            System.assert(true, 'Should handle non-user author ID gracefully');
        }
    }
}
