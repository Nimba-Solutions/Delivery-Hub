/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Works out which client a person belongs to from their email:
 *               the same address as a client's contact, else the same company
 *               domain. It never guesses: no match, a public mail domain or
 *               two possible clients all give null.
 * @author       Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation')
public with sharing class DeliveryClientMatchService {

    private static final Set<String> CLIENT_TYPES = new Set<String>{ 'Client', 'Both' };

    /** Anyone can have an address here, so the domain says nothing about the company. */
    private static final Set<String> PUBLIC_DOMAINS = new Set<String>{
        'gmail.com', 'googlemail.com', 'outlook.com', 'hotmail.com', 'live.com', 'msn.com', 'yahoo.com',
        'icloud.com', 'me.com', 'aol.com', 'proton.me', 'protonmail.com', 'gmx.com', 'mail.com'
    };

    /**
     * @description The client a person files for.
     * @param email Their email address.
     * @return The client's NetworkEntity__c id, or null when it isn't certain.
     */
    public static Id clientFor(String email) {
        if (String.isBlank(email) || !email.contains('@')) {
            return null;
        }
        String address = email.trim().toLowerCase();
        String domain = address.substringAfterLast('@');
        Set<Id> sameAddress = new Set<Id>();
        Set<Id> sameDomain = new Set<Id>();
        for (NetworkEntity__c client : [
            SELECT Id, ContactEmailTxt__c FROM NetworkEntity__c
            WHERE EntityTypePk__c IN :CLIENT_TYPES AND StatusPk__c = 'Active' AND ContactEmailTxt__c != NULL
            WITH SYSTEM_MODE
            LIMIT 5000
        ]) {
            String contact = client.ContactEmailTxt__c.trim().toLowerCase();
            if (contact == address) {
                sameAddress.add(client.Id);
            }
            if (contact.substringAfterLast('@') == domain && !PUBLIC_DOMAINS.contains(domain)) {
                sameDomain.add(client.Id);
            }
        }
        Set<Id> matches = sameAddress.isEmpty() ? sameDomain : sameAddress;
        return matches.size() == 1 ? new List<Id>(matches)[0] : null;
    }
}
