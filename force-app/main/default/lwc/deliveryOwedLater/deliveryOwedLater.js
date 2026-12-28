/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Hours done now and billed when something happens: the total by
 *               client and by what they wait for, with "Bill it now", "Write
 *               off" and a way to put more hours off.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import getOwedLater from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.getOwedLater";
import getBillable from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.getBillable";
import putOff from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.putOff";
import billNow from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.billNow";
import writeOff from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.writeOff";
import getAvailableClients from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDocumentController.getAvailableClients";
import { hoursText, lineText, dayText, moneyText, monthOptions, isBadDate, DATE_HELP } from "c/deliveryHoursText";

const messageOf = (err) => (err && err.body && err.body.message) || "Refresh the page and try again.";

export default class DeliveryOwedLater extends LightningElement {
    owed = null;
    loadError = "";
    resultMessage = "";
    formError = "";
    isSaving = false;
    isPicking = false;
    billingKey = null;
    writingOffKey = null;
    clientOptions = [];
    pickClient = null;
    pickMonth = monthOptions(0, 0)[0].value;
    billMonth = monthOptions(0, 0)[0].value;
    billable = null;
    chosen = [];
    wiredResult;

    @wire(getOwedLater)
    wiredOwed(result) {
        this.wiredResult = result;
        if (result.data) {
            this.owed = result.data;
            this.loadError = "";
        } else if (result.error) {
            this.owed = null;
            this.loadError = "These hours could not be loaded. Refresh the page to try again.";
        }
    }

    @wire(getAvailableClients)
    wiredClients({ data }) {
        if (data) {
            this.clientOptions = data;
        }
    }

    // Ahead too, so hours billed on the wrong coming month can be put off again.
    get monthOptions() {
        return monthOptions(-12, 2);
    }

    get billMonthOptions() {
        return monthOptions(-2, 2);
    }

    get hasPiles() {
        return this.owed !== null && this.owed.piles.length > 0;
    }

    get summary() {
        if (this.owed === null) {
            return this.loadError || "Loading...";
        }
        if (!this.hasPiles) {
            return "Nothing. No hours are waiting to be billed later.";
        }
        return `${this._worth(this.owed)}. None of it goes on an invoice until you bill it.`;
    }

    get viewPiles() {
        return this.owed.piles.map((p) => {
            const waits = [p.waitsFor, p.waitsUntil ? dayText(p.waitsUntil) : ""].filter(Boolean).join(", ");
            return {
                ...p,
                title: `${p.clientName || "No client"}: ${waits}`,
                detail: `${lineText(p.lines)}, ${this._worth(p)}`,
                itemText: p.items.join("; "),
                isBilling: this.billingKey === p.key,
                isWritingOff: this.writingOffKey === p.key,
                billLabel: `Bill ${hoursText(p.hours)}`,
                writeOffLabel: `Write off ${hoursText(p.hours)}`
            };
        });
    }

    get hasBillable() {
        return this.billable !== null && this.billable.length > 0;
    }

    get pickHint() {
        if (!this.pickClient) {
            return "Choose a client.";
        }
        return this.billable === null ? "Loading..." : "No billable hours that month.";
    }

    get billableOptions() {
        return this.billable.map((r) => ({
            label: `${dayText(r.workDate)}, ${r.itemLabel}: ${hoursText(r.hours)}${r.description ? ` (${r.description})` : ""}`,
            value: r.logId
        }));
    }

    get putOffLabel() {
        const hours = this.billable.filter((r) => this.chosen.includes(r.logId)).reduce((t, r) => t + r.hours, 0);
        return `Bill ${hoursText(Math.round(hours * 100) / 100)} later`;
    }

    handleRefresh() {
        this.resultMessage = "";
        return refreshApex(this.wiredResult);
    }

    handleOpenPick() {
        this.handleCancel();
        this.isPicking = true;
        this._loadBillable();
    }

    handleOpenBill(event) {
        this.handleCancel();
        this.billingKey = event.currentTarget.dataset.key;
    }

    handleOpenWriteOff(event) {
        this.handleCancel();
        this.writingOffKey = event.currentTarget.dataset.key;
    }

    handleCancel() {
        this.isPicking = false;
        this.billingKey = null;
        this.writingOffKey = null;
        this.formError = "";
        this.resultMessage = "";
    }

    handleClient(event) {
        this.pickClient = event.detail.value;
        this._loadBillable();
    }

    handleMonth(event) {
        this.pickMonth = event.detail.value;
        this._loadBillable();
    }

    handleBillMonth(event) {
        this.billMonth = event.detail.value;
    }

    handleChosen(event) {
        this.chosen = event.detail.value;
    }

    handlePutOff() {
        const waitsFor = String(this._field("waitsFor").value ?? "").trim();
        const waitsUntil = this._field("waitsUntil").value || null;
        if (!this.chosen.length) {
            this.formError = "Choose the hours first.";
            return Promise.resolve();
        }
        if (isBadDate(this._field("waitsUntil"))) {
            this.formError = `${DATE_HELP} Nothing was changed.`;
            return Promise.resolve();
        }
        if (!waitsFor && !waitsUntil) {
            this.formError = "Say what these hours are waiting for: an event or a date.";
            return Promise.resolve();
        }
        return this._run(putOff({ logIds: this.chosen, waitsFor, waitsUntil }), (r) => `${hoursText(r.hours)} put off.${this._drafts(r)}`);
    }

    handleBill(event) {
        const month = this.billMonthOptions.find((m) => m.value === this.billMonth).label;
        return this._run(
            billNow({ logIds: this._pile(event).logIds, billMonth: this.billMonth }),
            (r) => (r.invoices.length ? `${hoursText(r.hours)} billed on ${month}.${this._drafts(r)}` : `${hoursText(r.hours)} will be on the ${month} invoice when it is made.`)
        );
    }

    handleWriteOff(event) {
        const reason = String(this._field("reason").value ?? "").trim();
        if (!reason) {
            this.formError = "Say why these hours will never be billed.";
            return Promise.resolve();
        }
        return this._run(writeOff({ logIds: this._pile(event).logIds, reason }), (h) => `${hoursText(h)} written off.`);
    }

    async _loadBillable() {
        this.chosen = [];
        this.billable = null;
        if (!this.pickClient) {
            return;
        }
        const asked = `${this.pickClient}${this.pickMonth}`;
        let rows = [];
        try {
            rows = await getBillable({ clientId: this.pickClient, monthStart: this.pickMonth });
        } catch (err) {
            this.formError = messageOf(err);
        }
        if (asked === `${this.pickClient}${this.pickMonth}`) {
            this.billable = rows;
        }
    }

    _worth({ hours, amount, hoursNoRate }) {
        const parts = [hoursText(hours)];
        if (amount) {
            parts.push(moneyText(amount));
        }
        if (hoursNoRate) {
            parts.push(`${hoursNoRate === hours ? "no hourly rate is set" : `${hoursText(hoursNoRate)} of it with no hourly rate`}`);
        }
        return parts.join(", ");
    }

    // Drafts are frozen copies, so the server makes the affected ones again.
    _drafts(r) {
        return r.invoices.map((said) => ` ${said}.`).join("");
    }

    _pile(event) {
        return this.owed.piles.find((p) => p.key === event.currentTarget.dataset.key);
    }

    _field(name) {
        return this.template.querySelector(`[data-field="${name}"]`);
    }

    async _run(promise, done) {
        this.isSaving = true;
        this.formError = "";
        try {
            const message = done(await promise);
            this.handleCancel();
            this.resultMessage = message;
        } catch (err) {
            this.formError = messageOf(err);
        }
        await refreshApex(this.wiredResult);
        // The pile may be gone, and its form with it. The reason must still show.
        const key = this.billingKey || this.writingOffKey;
        if (this.formError && key && !(this.owed && this.owed.piles.some((p) => p.key === key))) {
            const why = this.formError;
            this.handleCancel();
            this.resultMessage = why;
        }
        this.isSaving = false;
    }
}
