/**
 * @name         Delivery Hub
 * @license      BSL 1.1 - See LICENSE.md
 * @description  Back-fills deprecated-but-still-REQUIRED legacy fields on subscriber orgs.
 *
 *               WHY THIS EXISTS
 *               ---------------
 *               Fields renamed in #590 (e.g. BountyClaim__c.ClaimantEmailTxt__c ->
 *               ClaimantEmail__c) and the old WorkItemDependency__c Blocked/BlockingWorkItemId__c
 *               lookups were removed from source, but an unlocked-package upgrade does NOT delete
 *               them from a subscriber org: they stay behind as manageableState
 *               "deprecatedEditable" with Required=true (verified in client-prod 2026-11-23, and the
 *               unpackaged/pre destructive step only runs in CI flows, never on a subscriber).
 *               Every insert that leaves them blank fails with REQUIRED_FIELD_MISSING, in tests
 *               AND in production (Gantt dependency create, bounty claim).
 *
 *               Because the fields are not in source they cannot be referenced statically, so this
 *               copies the value of the current replacement field into the legacy one via the
 *               describe map. It is a no-op when the legacy field does not exist (CI/dev orgs) or
 *               is not required, so it is safe everywhere.
 * @author Cloud Nimbus LLC
 */
public with sharing class DeliveryLegacyFieldFiller {

    /** @description legacy field local name -> current replacement local name. */
    private static final Map<String, String> LEGACY_TO_CURRENT = new Map<String, String>{
        'BlockedWorkItemId__c' => 'BlockedWorkItemLookup__c',
        'BlockingWorkItemId__c' => 'BlockingWorkItemLookup__c',
        'ClaimantEmailTxt__c' => 'ClaimantEmail__c'
    };

    /**
     * @description Populates any still-required legacy field from its replacement field.
     * @param records Records about to be inserted (any SObject type; unrelated types are ignored).
     */
    public static void fill(List<SObject> records) {
        if (records == null) {
            return;
        }
        Map<Schema.SObjectType, Map<String, Schema.DescribeFieldResult>> byType =
            new Map<Schema.SObjectType, Map<String, Schema.DescribeFieldResult>>();
        for (SObject rec : records) {
            Schema.SObjectType t = rec.getSObjectType();
            if (!byType.containsKey(t)) {
                byType.put(t, describeByLocalName(t));
            }
            fillRecord(rec, byType.get(t));
        }
    }

    /**
     * @description Field describes for a type, keyed by unprefixed API name.
     * @param t SObject type to describe.
     * @return Map of unprefixed field API name to its describe.
     */
    private static Map<String, Schema.DescribeFieldResult> describeByLocalName(Schema.SObjectType t) {
        Map<String, Schema.DescribeFieldResult> byLocal = new Map<String, Schema.DescribeFieldResult>();
        for (Schema.SObjectField f : t.getDescribe().fields.getMap().values()) {
            Schema.DescribeFieldResult d = f.getDescribe();
            byLocal.put(unprefixed(d.getName()), d);
        }
        return byLocal;
    }

    /**
     * @description Copies each replacement value into its still-required legacy field on one record.
     * @param rec Record about to be inserted.
     * @param fields Field describes for the record's type, keyed by unprefixed API name.
     */
    private static void fillRecord(SObject rec, Map<String, Schema.DescribeFieldResult> fields) {
        for (String legacy : LEGACY_TO_CURRENT.keySet()) {
            Schema.DescribeFieldResult legacyField = fields.get(legacy);
            Schema.DescribeFieldResult currentField = fields.get(LEGACY_TO_CURRENT.get(legacy));
            if (legacyField == null || currentField == null || legacyField.isNillable()) {
                continue;
            }
            copyIfBlank(rec, legacyField.getName(), currentField.getName());
        }
    }

    /**
     * @description Sets target from source when target is blank and source is not.
     * @param rec Record to update.
     * @param target Field API name to fill.
     * @param source Field API name to copy from.
     */
    private static void copyIfBlank(SObject rec, String target, String source) {
        if (rec.get(target) != null) {
            return;
        }
        Object value = rec.get(source);
        if (value != null) {
            rec.put(target, value);
        }
    }

    /**
     * @description Strips a leading namespace ("delivery__") so lookups work whether or not the
     *              org is namespaced. getLocalName() is NOT used: its result depends on the
     *              namespace of the calling code.
     * @param apiName Field API name, possibly namespace-prefixed.
     * @return API name without the namespace prefix.
     */
    private static String unprefixed(String apiName) {
        return apiName.countMatches('__') > 1 ? apiName.substringAfter('__') : apiName;
    }

    /**
     * @description Single-record convenience overload.
     * @param record Record about to be inserted.
     */
    public static void fill(SObject record) {
        fill(new List<SObject>{ record });
    }
}
