/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  The "First steps" card on Home: takes an admin of an empty org to
 *               the first work item sent for approval. Every tick is read from
 *               real records, and the card goes away when all are done.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity')
public with sharing class DeliveryFirstStepsController {

    private static final Integer TITLE_MAX = 255;
    private static final Integer NAME_MAX = 80;

    /** @description What is done so far. A blank value means that step is open. */
    public class Steps {
        /** False for anyone but an admin, and once everything is done. */
        @AuraEnabled public Boolean show = false;
        /** The org has its default settings. An unlocked package can't make them while it installs. */
        @AuraEnabled public Boolean isSetUp = false;
        /** Whose name goes on invoices: the oldest vendor, the same one the invoice reads. */
        @AuraEnabled public String companyName;
        @AuraEnabled public Id clientId;
        @AuraEnabled public String clientName;
        @AuraEnabled public Decimal rate;
        @AuraEnabled public String approverName;
        @AuraEnabled public List<Choice> approvers = new List<Choice>();
        @AuraEnabled public Id itemId;
        @AuraEnabled public String itemTitle;
        /** An offer has gone out at least once. */
        @AuraEnabled public Boolean isSent = false;
    }

    /** @description One person who can approve. */
    public class Choice {
        @AuraEnabled public String label;
        @AuraEnabled public Id value;
    }

    /**
     * @description Where this org stands. Read fresh each time, never cached.
     * @return The steps; show is false when there is nothing to do.
     */
    @AuraEnabled
    public static Steps getSteps() {
        Steps s = new Steps();
        if (!DeliveryAccessService.isAdmin()) {
            return s;
        }
        s.isSetUp = DeliveryHubSettings__c.getOrgDefaults().Id != null;
        List<NetworkEntity__c> companies = [
            SELECT Name FROM NetworkEntity__c WHERE EntityTypePk__c IN ('Vendor', 'Both')
            WITH SYSTEM_MODE ORDER BY CreatedDate ASC LIMIT 1
        ];
        s.companyName = companies.isEmpty() ? null : companies[0].Name;
        // A client with a rate counts as done, whichever client was added first.
        List<NetworkEntity__c> clients = [
            SELECT Id, Name, DefaultHourlyRateCurrency__c FROM NetworkEntity__c
            WHERE EntityTypePk__c = 'Client'
            WITH SYSTEM_MODE
            ORDER BY DefaultHourlyRateCurrency__c DESC NULLS LAST, CreatedDate
            LIMIT 1
        ];
        if (!clients.isEmpty()) {
            s.clientId = clients[0].Id;
            s.clientName = clients[0].Name;
            s.rate = clients[0].DefaultHourlyRateCurrency__c;
        }
        readApprover(s);
        List<WorkItem__c> items = [
            SELECT Id, Name, BriefDescriptionTxt__c FROM WorkItem__c
            WHERE ClientNetworkEntityLookup__c != NULL
            WITH SYSTEM_MODE ORDER BY CreatedDate LIMIT 1
        ];
        if (!items.isEmpty()) {
            s.itemId = items[0].Id;
            s.itemTitle = String.isBlank(items[0].BriefDescriptionTxt__c) ? items[0].Name : items[0].BriefDescriptionTxt__c;
        }
        s.isSent = [
            SELECT COUNT() FROM WorkRequest__c
            WHERE StatusPk__c != NULL AND StatusPk__c NOT IN ('Draft', 'Inactive')
            WITH SYSTEM_MODE LIMIT 1
        ] > 0;
        s.show = !(s.isSetUp && s.isSent && s.companyName != null && s.itemId != null && s.approverName != null && s.rate != null && s.rate > 0);
        return s;
    }

    /**
     * @description Makes the default settings, starts the background jobs and gives the admin access.
     */
    @AuraEnabled
    public static void setUp() {
        requireAdmin();
        DeliveryHubInstallHandler.setUpOrg();
    }

    /**
     * @description Adds the company that does the work and sends the invoices.
     * @param companyName Its name, as it should read on an invoice.
     */
    @AuraEnabled
    public static void saveCompany(String companyName) {
        requireAdmin();
        requireName(companyName, 'Enter your company\'s name first.');
        if ([SELECT COUNT() FROM NetworkEntity__c WHERE EntityTypePk__c IN ('Vendor', 'Both') WITH SYSTEM_MODE] > 0) {
            throw refusal('Your company is already here. Refresh the page.');
        }
        save(new NetworkEntity__c(Name = companyName.trim(), EntityTypePk__c = 'Vendor', StatusPk__c = 'Active'));
    }

    /**
     * @description Adds the client, or fills in the rate of the one there is.
     * @param clientId The client to complete, or null for a new one.
     * @param clientName Their name.
     * @param email Their contact's email, or blank. Issues they report are matched to it.
     * @param rate Dollars an hour.
     */
    @AuraEnabled
    public static void saveClient(Id clientId, String clientName, String email, Decimal rate) {
        requireAdmin();
        requireName(clientName, 'Enter the client\'s name first.');
        if (rate == null || rate <= 0) {
            throw refusal('Enter what an hour costs, above zero.');
        }
        if (String.isNotBlank(email) && !Pattern.matches('[^@\\s]+@[^@\\s]+\\.[^@\\s]+', email.trim())) {
            throw refusal('That email address isn\'t complete.');
        }
        if (clientId != null && [SELECT COUNT() FROM NetworkEntity__c WHERE Id = :clientId AND EntityTypePk__c = 'Client' WITH SYSTEM_MODE] == 0) {
            throw refusal('That is not a client. Refresh the page.');
        }
        NetworkEntity__c client = new NetworkEntity__c(
            Id = clientId, Name = clientName.trim(), DefaultHourlyRateCurrency__c = rate, EntityTypePk__c = 'Client', StatusPk__c = 'Active');
        if (String.isNotBlank(email)) {
            client.ContactEmailTxt__c = email.trim();
        }
        save(client);
    }

    /**
     * @description Chooses who approves hours when nobody else is named.
     * @param userId One of the people offered by getSteps.
     */
    @AuraEnabled
    public static void saveApprover(Id userId) {
        requireAdmin();
        if (userId == null || !people().containsKey(userId)) {
            throw refusal('Choose a person from the list.');
        }
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        settings.ApproverUserIdTxt__c = userId;
        save(settings);
    }

    /**
     * @description Adds the first piece of work, already past Intake.
     * @param title What it is.
     * @param details More about it, or blank.
     * @param clientId Who it is for.
     * @return The new item.
     */
    @AuraEnabled
    public static Id saveItem(String title, String details, Id clientId) {
        requireAdmin();
        if (String.isBlank(title)) {
            throw refusal('Say what the work is first.');
        }
        if (title.trim().length() > TITLE_MAX) {
            throw refusal('The title can hold 255 characters. Put the rest in the details.');
        }
        if (clientId == null) {
            throw refusal('Add the client first.');
        }
        WorkItem__c item = new WorkItem__c(
            BriefDescriptionTxt__c = title.trim(),
            // Shown as rich text, so what was typed is escaped to arrive whole.
            DetailsTxt__c = String.isBlank(details) ? null : details.trim().escapeHtml4().replace('\n', '<br>'),
            ClientNetworkEntityLookup__c = clientId, StageNamePk__c = 'Backlog', ActivatedDateTime__c = Datetime.now());
        save(item);
        return item.Id;
    }

    // ── Internals ───────────────────────────────────────────────────────

    private static void readApprover(Steps s) {
        Map<Id, String> people = people();
        Id approverId = DeliveryApproverService.resolveDefaultApproverId();
        s.approverName = approverId == null ? null : people.get(approverId);
        for (Id userId : people.keySet()) {
            Choice c = new Choice();
            c.label = people.get(userId);
            c.value = userId;
            s.approvers.add(c);
        }
    }

    // The admin can always choose themselves, even before anyone has a permission set.
    private static Map<Id, String> people() {
        Map<Id, String> people = DeliveryAccessService.possibleApprovers();
        if (!people.containsKey(UserInfo.getUserId())) {
            people.put(UserInfo.getUserId(), UserInfo.getName());
        }
        return people;
    }

    private static void save(SObject record) {
        try {
            Database.upsert(record, AccessLevel.SYSTEM_MODE);
        } catch (DmlException e) {
            throw refusal('Nothing was saved: ' + e.getDmlMessage(0));
        }
    }

    private static void requireName(String name, String missing) {
        if (String.isBlank(name)) {
            throw refusal(missing);
        }
        if (name.trim().length() > NAME_MAX) {
            throw refusal('The name can hold 80 characters.');
        }
    }

    private static void requireAdmin() {
        if (!DeliveryAccessService.isAdmin()) {
            throw refusal('Only a Delivery Hub admin can do this.');
        }
    }

    private static AuraHandledException refusal(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }
}
