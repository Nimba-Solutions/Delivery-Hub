/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  First steps for an empty org: your company, who you work for,
 *               who approves, the first piece of work, and sending it. Only the next step is
 *               open. Ticks come from real records, so work done elsewhere
 *               counts too, and the card goes away when all are done.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import WORK_ITEM from "@salesforce/schema/WorkItem__c";
import getSteps from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.getSteps";
import setUp from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.setUp";
import saveCompany from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveCompany";
import saveClient from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveClient";
import saveApprover from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveApprover";
import saveItem from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveItem";
import { dollarsText } from "c/deliveryHoursText";

// Plain text on purpose: a number box quietly turns "1,5" into 15.
const MONEY = /^\$?(\d{1,5}(\.\d{1,2})?)$/;

export default class DeliveryFirstSteps extends NavigationMixin(LightningElement) {
    steps = null;
    approverId = null;
    isSaving = false;
    error = "";

    connectedCallback() {
        this._load();
    }

    get isShown() {
        return Boolean(this.steps && this.steps.show);
    }

    get rows() {
        const s = this.steps;
        const rows = [
            { name: "setup", isDone: s.isSetUp === true, doneText: "this org is set up", title: "Set up this org", help: "Makes the default settings, starts the background jobs and gives you access. It sends nothing and connects to no other org. Give other people access in Salesforce Setup, under Permission Sets.", button: "Set up" },
            { name: "company", isCompany: true, isDone: Boolean(s.companyName), doneText: `${s.companyName} sends the invoices`, title: "Enter your own company", help: "This name goes on your invoices.", button: "Save company" },
            { name: "client", isClient: true, isDone: Boolean(s.clientName && s.rate > 0), doneText: `${s.clientName}, ${dollarsText(s.rate)} an hour`, title: "Add who you work for", help: "Their name, and what an hour costs. Invoices use it.", button: "Save client" },
            { name: "approver", isApprover: true, isDone: Boolean(s.approverName), doneText: `${s.approverName} approves the hours`, title: "Choose who approves the hours", help: "Work starts after this person says yes. It can be you.", button: "Save approver" },
            { name: "item", isItem: true, isDone: Boolean(s.itemId), doneText: s.itemTitle, title: "Add the first piece of work", help: "One thing the client wants done.", button: "Save work" },
            { name: "send", isDone: s.isSent === true, doneText: "an offer was sent for approval", title: "Send it for approval", help: "Open it, enter the hours in the Approval box and press Send.", button: "Open the work" }
        ];
        const now = rows.find((r) => !r.isDone);
        return rows.map((r) => ({ ...r, isNow: r === now }));
    }

    get summary() {
        return `${this.rows.filter((r) => r.isDone).length} of ${this.rows.length} done. This goes away when all are.`;
    }

    handleApprover(event) {
        this.approverId = event.detail.value;
    }

    handlePress() {
        const { name } = this.rows.find((r) => r.isNow);
        if (name === "setup") {
            this._save(setUp());
        } else if (name === "company") {
            const companyName = this._typed("company");
            this._save(companyName ? saveCompany({ companyName }) : null, "Enter your company's name first.");
        } else if (name === "client") {
            this._saveClient();
        } else if (name === "approver") {
            this._save(this.approverId ? saveApprover({ userId: this.approverId }) : null, "Choose a person first.");
        } else if (name === "item") {
            const title = this._typed("title");
            this._save(title ? saveItem({ title, details: this._typed("details"), clientId: this.steps.clientId }) : null, "Say what the work is first.");
        } else {
            this[NavigationMixin.Navigate]({
                type: "standard__recordPage",
                attributes: { recordId: this.steps.itemId, objectApiName: WORK_ITEM.objectApiName, actionName: "view" }
            });
        }
    }

    _saveClient() {
        const clientName = this._typed("name");
        const rate = MONEY.exec(this._typed("rate"));
        if (!clientName) {
            this.error = "Enter the client's name first.";
        } else if (!rate || Number(rate[1]) <= 0) {
            this.error = "Enter dollars an hour with a point for cents, like 100 or 87.50. Nothing was saved.";
        } else {
            this._save(saveClient({ clientId: this.steps.clientId || null, clientName, email: this._typed("email"), rate: Number(rate[1]) }));
        }
    }

    _typed(name) {
        return String(this.template.querySelector(`[data-field="${name}"]`).value ?? "").trim();
    }

    _save(promise, missing) {
        if (!promise) {
            this.error = missing;
            return;
        }
        this.error = "";
        this.isSaving = true;
        promise
            .then(() => this._load())
            .catch((err) => {
                this.error = (err && err.body && err.body.message) || "Nothing was saved. Refresh the page and try again.";
            })
            .finally(() => {
                this.isSaving = false;
            });
    }

    // Someone without access gets no card rather than an error.
    _load() {
        return getSteps()
            .then((s) => {
                this.steps = s;
            })
            .catch(() => {
                this.steps = null;
            });
    }
}
