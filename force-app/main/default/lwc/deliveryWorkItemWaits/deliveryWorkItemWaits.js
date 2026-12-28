/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  One plain line at the top of the work item page: what it is
 *               waiting on and what it is holding up. Shows nothing for items
 *               with no dependencies. The Dependencies card keeps the detail.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { CurrentPageReference, NavigationMixin } from "lightning/navigation";
import { getFieldValue, getRecord } from "lightning/uiRecordApi";
import WORK_ITEM_OBJECT from "@salesforce/schema/WorkItem__c";
import STAGE_FIELD from "@salesforce/schema/WorkItem__c.StageNamePk__c";
import BACK_REASON from "@salesforce/schema/WorkItem__c.SentBackReasonTxt__c";
import BACK_BY from "@salesforce/schema/WorkItem__c.SentBackByTxt__c";
import BACK_AT from "@salesforce/schema/WorkItem__c.SentBackDateTime__c";
import CLIENT_FIELD from "@salesforce/schema/WorkItem__c.ClientNetworkEntityLookup__c";
import APPROVED_FIELD from "@salesforce/schema/WorkItem__c.ClientPreApprovedHoursNumber__c";
import getDependencies from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemDependenciesController.getDependencies";

const MAX_NAMED = 3;
const OFFER_STAGES = ["Ready for Final Approval", "Final Approving"];
const noun = (n) => (n === 1 ? "1 item" : `${n} items`);

export default class DeliveryWorkItemWaits extends NavigationMixin(LightningElement) {
    @api recordId;
    data;
    loadFailed = false;
    wiredResult;
    record;
    stage;

    // Coming back to this page: the item it waits on may have finished meanwhile.
    @wire(CurrentPageReference)
    wiredPage() {
        this._refresh();
    }

    // The item's own stage changed while the page was open.
    @wire(getRecord, { recordId: "$recordId", fields: [STAGE_FIELD], optionalFields: [BACK_REASON, BACK_BY, BACK_AT, CLIENT_FIELD, APPROVED_FIELD] })
    wiredRecord({ data }) {
        this.record = data || this.record;
        const stage = data ? getFieldValue(data, STAGE_FIELD) : undefined;
        if (stage && this.stage && stage !== this.stage) {
            this._refresh();
        }
        this.stage = stage || this.stage;
    }

    _refresh() {
        if (this.wiredResult) {
            refreshApex(this.wiredResult);
        }
    }

    @wire(getDependencies, { workItemId: "$recordId" })
    wiredDependencies(result) {
        this.wiredResult = result;
        const { data, error } = result;
        if (data) {
            this.data = data;
            this.loadFailed = false;
        } else if (error) {
            this.data = undefined;
            this.loadFailed = true;
        }
    }

    get lines() {
        return [...this.noClient, ...this.sentBack, ...this.waits];
    }

    // Until an offer goes out: after that a blank client is somebody's choice.
    get noClient() {
        const value = (field) => getFieldValue(this.record, field);
        const beforeOffer = this.data && this.data.notStarted && !(value(APPROVED_FIELD) > 0) && !OFFER_STAGES.includes(value(STAGE_FIELD));
        if (!this.record || value(CLIENT_FIELD) !== null || !beforeOffer) {
            return [];
        }
        return [{ key: "client", className: "waits waits_open", lead: "Client not known.", items: [], more: " Set the client on this item before you send an offer." }];
    }

    // Sent back from Close Outs: the reason stays on top until the item ships again.
    get sentBack() {
        const reason = this.record && getFieldValue(this.record, BACK_REASON);
        if (!reason) {
            return [];
        }
        const day = new Date(getFieldValue(this.record, BACK_AT)).toLocaleDateString(undefined, { day: "numeric", month: "short" });
        return [{ key: "back", className: "waits waits_open", lead: `Sent back ${day} by ${getFieldValue(this.record, BACK_BY)}:`, items: [], more: ` ${reason}` }];
    }

    get waits() {
        if (this.loadFailed) {
            return [{ key: "failed", className: "waits waits_open", lead: "What this waits on could not be loaded. Refresh the page.", items: [] }];
        }
        // A finished item is not waiting on anything.
        if (!this.data || this.data.isFinished) {
            return [];
        }
        const lines = [];
        const blocks = (d) => !d.type || d.type === "Blocks";
        const blockedBy = (this.data.blockedBy || []).filter(blocks);
        const open = blockedBy.filter((d) => !d.finished);
        const held = (this.data.blocking || []).filter((d) => blocks(d) && !d.finished);
        if (open.length) {
            lines.push(this._line("waiting", "waits waits_open", `Waiting on ${noun(open.length)}:`, open, true));
        } else if (blockedBy.length && this.data.notStarted) {
            lines.push({ key: "ready", className: "waits waits_ready", lead: "Ready to start. Everything it was waiting on is finished.", items: [] });
        }
        if (held.length) {
            lines.push(this._line("holding", "waits", `Holding up ${noun(held.length)}:`, held, false));
        }
        return lines;
    }

    _line(key, className, lead, rows, withStage) {
        const shown = rows.slice(0, MAX_NAMED);
        const extra = rows.length - shown.length;
        return {
            key,
            className,
            lead,
            items: shown.map((d, i) => ({
                id: d.id,
                label: d.title || d.name,
                suffix: `${withStage && d.stage ? ` (${d.stage})` : ""}${i < shown.length - 1 ? "," : ""}`
            })),
            more: extra > 0 ? ` and ${extra} more` : ""
        };
    }

    handleOpen(event) {
        this[NavigationMixin.Navigate]({
            type: "standard__recordPage",
            attributes: { recordId: event.currentTarget.dataset.id, objectApiName: WORK_ITEM_OBJECT.objectApiName, actionName: "view" }
        });
    }
}
