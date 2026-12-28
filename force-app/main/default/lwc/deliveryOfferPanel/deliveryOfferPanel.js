/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Approval panel on the work item page. Says where the item
 *               stands with its approver, and sends the whole offer in one
 *               click: hours, approver, request and stage.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { CurrentPageReference } from "lightning/navigation";
import { getFieldValue, getRecord, notifyRecordUpdateAvailable } from "lightning/uiRecordApi";
import STAGE_FIELD from "@salesforce/schema/WorkItem__c.StageNamePk__c";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import { HOURS_HELP, hoursText, isBlank, overBy, readHours } from "c/deliveryHoursText";
import getOffer from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.getOffer";
import askForMore from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.askForMore";
import sendProject from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.sendProject";
import sendOffer from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.sendOffer";

const REASON_MAX = 255;

export default class DeliveryOfferPanel extends LightningElement {
    @api recordId;
    offer;
    hours = "";
    approverId = null;
    errorMessage = "";
    loadFailed = false;
    isSaving = false;
    isAsking = false;
    extraHours = "";
    reason = "";
    wiredResult;
    stage;

    // Coming back to this page: the offer may have been answered meanwhile.
    @wire(CurrentPageReference)
    wiredPage() {
        this._refresh();
    }

    // The item moved while the page was open.
    @wire(getRecord, { recordId: "$recordId", fields: [STAGE_FIELD] })
    wiredRecord({ data }) {
        const stage = data ? getFieldValue(data, STAGE_FIELD) : undefined;
        if (stage && this.stage && stage !== this.stage) {
            this._refresh();
        }
        this.stage = stage || this.stage;
    }

    _refresh() {
        return this.wiredResult ? refreshApex(this.wiredResult) : Promise.resolve();
    }

    @wire(getOffer, { workItemId: "$recordId" })
    wiredOffer(result) {
        this.wiredResult = result;
        if (result.data) {
            this.offer = result.data;
            this.loadFailed = false;
            this.hours = result.data.estimatedHours ? String(result.data.estimatedHours) : "";
            this.approverId = result.data.approverId || null;
        } else if (result.error || result.data === null) {
            this.offer = undefined;
            this.loadFailed = true;
        }
    }

    get showForm() {
        return Boolean(this.offer && !this.project && this.offer.canSend && (this.offer.state === "not_sent" || this.offer.state === "declined"));
    }

    get canAsk() {
        return Boolean(this.offer && !this.project && this.offer.canSend && this.offer.state === "approved");
    }

    // Stays until enough hours are approved, also while an ask for more is waiting.
    get overrun() {
        const o = this.offer;
        const over = o && o.approvedHours > 0 ? overBy(o.approvedHours, o.loggedHours) : 0;
        return over ? `Over by ${hoursText(over)}.` : "";
    }

    get extraDeclined() {
        return this.offer && this.offer.state === "approved" && this.offer.extraDeclinedReason
            ? `Extra hours not approved: ${this.offer.extraDeclinedReason}`
            : "";
    }

    // With open items under it, this is a project: its steps are offered, each with its own hours.
    get project() {
        return this.offer ? this.offer.project : undefined;
    }

    get projectText() {
        const p = this.project;
        const parts = [
            p.approved ? `${p.approved} approved (${hoursText(p.approvedHours)})` : "",
            p.waiting ? `${p.waiting} waiting for an answer` : "",
            p.ready ? `${p.ready} ready to send (${hoursText(p.readyHours)})` : "",
            p.declined ? `${p.declined} declined or put off` : "",
            p.withoutHours.length ? `${p.withoutHours.length} without hours` : ""
        ].filter(Boolean);
        return `${p.steps} open ${p.steps === 1 ? "step" : "steps"}: ${parts.join(", ")}.`;
    }

    get missingText() {
        const titles = this.project.withoutHours;
        return titles.length ? `Add hours before these can be sent: ${titles.join(", ")}.` : "";
    }

    get canSendProject() {
        return this.offer.canSend && this.project.ready > 0;
    }

    get sendProjectLabel() {
        const n = this.project.ready;
        return `Send ${n} ${n === 1 ? "step" : "steps"} for approval`;
    }

    async handleSendProject() {
        if (!this.approverId) {
            this.errorMessage = "Choose who approves this. Nothing was sent.";
            return;
        }
        const total = this.project.ready;
        this.isSaving = true;
        this.errorMessage = "";
        try {
            const waiting = await sendProject({ projectId: this.recordId, approverId: this.approverId, expected: total });
            const auto = total - waiting;
            this.dispatchEvent(new ShowToastEvent({
                title: "Sent",
                message: `${waiting} waiting for an answer${auto ? `, ${auto} approved by the standing allowance` : ""}.`,
                variant: "success"
            }));
        } catch (error) {
            this.errorMessage = (error && error.body && error.body.message) || "That didn't work. Refresh the page and try again.";
        } finally {
            this.isSaving = false;
            await this._refresh();
        }
    }

    get approverOptions() {
        return (this.offer && this.offer.approvers) || [];
    }

    get sendLabel() {
        return this.offer && this.offer.state === "declined" ? "Send again for approval" : "Send for approval";
    }

    get statusText() {
        if (this.loadFailed) {
            return "This could not be loaded. Refresh the page.";
        }
        const o = this.offer;
        if (!o) {
            return "Loading...";
        }
        if (o.state === "waiting") {
            const day = new Date(o.waitingSince).toLocaleDateString(undefined, { day: "numeric", month: "short" });
            const who = `Waiting for ${o.waitingFor || "an approver (nobody is named)"} since ${day}`;
            return o.waitingIsExtra
                ? `Approved for ${hoursText(o.approvedHours || 0)}, ${hoursText(o.loggedHours || 0)} used. ${who}: ${hoursText(o.waitingHours || 0)} extra.`
                : `${who}: ${hoursText(o.waitingHours || 0)}.`;
        }
        if (o.state === "approved") {
            return `Approved for ${hoursText(o.approvedHours)}. ${hoursText(o.loggedHours || 0)} used.`;
        }
        if (o.state === "declined") {
            if (o.deferred) {
                return `Not now. ${o.declineReason}`;
            }
            return `Declined${o.declineReason ? `: ${o.declineReason}` : "."}`;
        }
        return o.loggedHours > 0 ? `Not sent for approval yet. ${hoursText(o.loggedHours)} already used, none approved.` : "Not sent for approval yet.";
    }

    handleOpenAsk() {
        this.isAsking = true;
        this.errorMessage = "";
    }

    handleCancelAsk() {
        this.isAsking = false;
        this.extraHours = "";
        this.reason = "";
        this.errorMessage = "";
    }

    handleExtra(event) {
        this.extraHours = event.detail.value;
        this.errorMessage = "";
    }

    handleReason(event) {
        this.reason = event.detail.value;
        this.errorMessage = "";
    }

    handleAsk() {
        const hours = readHours(this.extraHours);
        const reason = (this.reason || "").trim();
        if (!hours) {
            this.errorMessage = isBlank(this.extraHours) ? "Enter the extra hours first. Nothing was sent." : `${HOURS_HELP} Nothing was sent.`;
            return;
        }
        if (!reason) {
            this.errorMessage = "Say why, so the approver can decide. Nothing was sent.";
            return;
        }
        if (reason.length > REASON_MAX) {
            this.errorMessage = `The reason can hold ${REASON_MAX} characters. This is ${reason.length - REASON_MAX} too many. Nothing was sent.`;
            return;
        }
        this._run(askForMore({ workItemId: this.recordId, extraHours: hours, reason }), () => {
            this.handleCancelAsk();
            return ["Sent", `${hoursText(hours)} extra sent for approval: ${this.offer.itemLabel}.`];
        });
    }

    handleHours(event) {
        this.hours = event.detail.value;
        this.errorMessage = "";
    }

    handleApprover(event) {
        this.approverId = event.detail.value;
        this.errorMessage = "";
    }

    handleSend() {
        const hours = readHours(this.hours);
        if (!hours) {
            this.errorMessage = isBlank(this.hours) ? "Enter the hours first. Nothing was sent." : `${HOURS_HELP} Nothing was sent.`;
            return;
        }
        if (!this.approverId) {
            this.errorMessage = "Choose who approves this. Nothing was sent.";
            return;
        }
        this._run(sendOffer({ workItemId: this.recordId, hours, approverId: this.approverId }), (approvedNow) =>
            approvedNow
                ? ["Approved", `${hoursText(hours)} fits the approver's standing allowance, so work can start: ${this.offer.itemLabel}.`]
                : ["Sent", `${hoursText(hours)} sent for approval: ${this.offer.itemLabel}.`]
        );
    }

    // describe(result) gives the confirmation's title and message.
    _run(promise, describe) {
        this.isSaving = true;
        this.errorMessage = "";
        promise
            .then((result) => {
                const [title, message] = describe(result);
                this.dispatchEvent(new ShowToastEvent({ title, message, variant: "success" }));
                notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            })
            .catch((err) => {
                this.errorMessage = (err && err.body && err.body.message) || "It could not be sent. Nothing was changed.";
            })
            .finally(() => {
                this.isSaving = false;
                return this._refresh();
            });
    }
}
