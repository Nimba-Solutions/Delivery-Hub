/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Settings card that lets an admin hide individual home-page LWC widgets
 *               from the Delivery Hub app Home page, so the Home page only surfaces what
 *               works. Each toggle is "Show on Home" — ON = shown (safe default), OFF =
 *               hidden. Fully reversible. Backed by inverted HideHome…DateTime__c fields on
 *               DeliveryHubSettings__c via DeliveryHomeVisibilityController. Composed into
 *               deliverySettingsContainer (not exposed standalone).
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, track, wire } from 'lwc';
import isSimpleViewOn from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySimpleViewController.isOn';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getHiddenHomeComponents from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHomeVisibilityController.getHiddenHomeComponents';
import setHiddenHomeComponents from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHomeVisibilityController.setHiddenHomeComponents';

// The hideable home-page components, in display order. Keys MUST match both the
// LWC component names and the keys DeliveryHomeVisibilityController emits.
const COMPONENTS = [
    {
        key: 'deliveryGettingStarted',
        label: 'Getting Started Wizard',
        help: 'The guided onboarding / connection wizard.'
    },
    {
        key: 'deliveryHubSetup',
        label: 'Delivery Hub Setup',
        help: 'The connection-setup / quickstart card.'
    },
    {
        key: 'deliveryBudgetSummary',
        label: 'Budget Summary (System Pulse)',
        help: 'Month-over-month hours, active work items, and connection health.'
    },
    {
        key: 'deliveryExecutiveDashboard',
        label: 'Executive Dashboard',
        help: 'The Custom-Metadata-driven dashboard cards.'
    },
    {
        key: 'deliveryFeatureApprovalInbox',
        label: 'Pending Approvals Inbox',
        help: 'Feature-toggle approval requests assigned to the running user.'
    },
    {
        key: 'deliveryPacingForecast',
        label: 'Portfolio Pacing & Forecast',
        help: 'Logged hours, amortized target, and run-rate forecast.'
    },
    {
        key: 'deliveryIntakeQueue',
        label: 'Intake Queue',
        help: 'New inbound work to triage onto the timeline or resolve.'
    },
    {
        key: 'deliveryApprovalQueue',
        label: 'Pending Work Approvals',
        help: 'Offer-Sent work requests awaiting a decision.'
    },
    {
        key: 'deliveryUnapprovedHoursQueue',
        label: 'Hours without approval',
        help: 'Hours logged on requests nobody has approved yet (only while the Unapproved Hours Flag setting is on).'
    },
    {
        key: 'deliveryInFlightQueue',
        label: 'In Flight',
        help: 'Work between Ready for Development and Deploying: what the team is on right now (read-only).'
    },
    {
        key: 'deliveryApprovalSummaryCard',
        label: 'Approval Agenda',
        help: 'Hours approved, pending, and approved-in-flight tiles.'
    },
    {
        key: 'deliveryFeatureCockpit',
        label: 'Feature Cockpit',
        help: 'The feature catalog with admin enable/disable toggles.'
    },
    {
        key: 'deliveryClientDashboard',
        label: 'Client Dashboard',
        help: 'The client-facing greeting, attention, in-flight, and recent sections.'
    },
    {
        key: 'deliveryCloseOutQueue',
        label: 'Close Outs',
        help: 'Deployed-to-Prod items awaiting close-out verification (back of the pipeline).'
    }
];

export default class DeliveryHomeVisibilitySettingsCard extends LightningElement {
    @track hiddenMap = {};
    isLoading = true;
    isSimple = false;

    @wire(isSimpleViewOn)
    wiredSimple({ data }) {
        const was = this.isSimple;
        this.isSimple = data === true;
        if (was && !this.isSimple) {
            // The first read is cached with everything hidden. Saving no change answers with what is true now.
            setHiddenHomeComponents({ hidden: {} }).then((fresh) => {
                this.hiddenMap = fresh || this.hiddenMap;
            }).catch(() => {});
        }
    }

    connectedCallback() {
        this.loadVisibility();
    }

    async loadVisibility() {
        try {
            const map = await getHiddenHomeComponents();
            this.hiddenMap = map || {};
        } catch (error) {
            this.showToast('Error Loading Home Visibility', error.body ? error.body.message : error.message, 'error');
        } finally {
            this.isLoading = false;
        }
    }

    // Build the render model. Each toggle is "Show on Home": checked = shown = NOT hidden.
    get toggles() {
        return COMPONENTS.map((c) => ({
            key: c.key,
            label: c.label,
            help: c.help,
            shown: this.hiddenMap[c.key] !== true
        }));
    }

    async handleToggle(event) {
        const key = event.target.dataset.key;
        const shown = event.target.checked; // ON = show on Home
        const previous = { ...this.hiddenMap };
        // Optimistically reflect the new state, then persist.
        const next = { ...this.hiddenMap, [key]: !shown };
        this.hiddenMap = next;
        try {
            const fresh = await setHiddenHomeComponents({ hidden: { [key]: !shown } });
            this.hiddenMap = fresh || next;
        } catch (error) {
            // Revert on failure — the bound getter resets the toggle DOM.
            this.hiddenMap = previous;
            this.showToast('Error Saving Home Visibility', error.body ? error.body.message : error.message, 'error');
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
