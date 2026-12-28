/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Simple view: one switch that leaves only the screens the main
 *               loop needs. It lies on top of the show-or-hide choices made one
 *               by one, so turning it off brings those back exactly. It hides
 *               screens; it is not a permission.
 * @author       Cloud Nimbus LLC
 */
public with sharing class DeliverySimpleViewController {

    /** Home cards the loop doesn't use, by component name. */
    private static final Set<String> EXTRA_HOME = new Set<String>{
        'deliveryBudgetSummary', 'deliveryExecutiveDashboard', 'deliveryFeatureApprovalInbox', 'deliveryGettingStarted',
        'deliveryHubSetup', 'deliveryPacingForecast', 'deliveryApprovalSummaryCard', 'deliveryFeatureCockpit', 'deliveryClientDashboard'
    };

    /** Workspace tabs the loop doesn't use. Settings is never hidden: the switch is there. */
    private static final Set<String> EXTRA_TABS = new Set<String>{
        'huddle', 'timeline', 'activity', 'guide', 'forecast', 'templates', 'analytics', 'velocity', 'workflows'
    };

    /**
     * @description Whether simple view is on.
     * @return true while it is.
     */
    @AuraEnabled(cacheable=true)
    public static Boolean isOn() {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        return settings != null && settings.SimpleViewDateTime__c != null;
    }

    /**
     * @description Turns simple view on or off for everyone in the org.
     * @param turnOn The new state.
     * @return The state after saving.
     */
    @AuraEnabled
    public static Boolean setOn(Boolean turnOn) {
        DeliveryAccessService.requireAdmin('change what everyone sees');
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getOrgDefaults();
        settings.SimpleViewDateTime__c = turnOn == true ? Datetime.now() : null;
        Database.upsert(settings, AccessLevel.SYSTEM_MODE);
        return isOn();
    }

    /**
     * @description Whether simple view hides this Home card or workspace tab.
     * @param name Component name or tab value.
     * @return true when it is on and the loop doesn't use the screen.
     */
    public static Boolean hides(String name) {
        return isOn() && (EXTRA_HOME.contains(name) || EXTRA_TABS.contains(name));
    }
}
