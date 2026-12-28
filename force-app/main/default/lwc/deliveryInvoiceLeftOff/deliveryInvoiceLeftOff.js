/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Shown above an invoice to the person running the work: which
 *               hours of its period are not on it, and why. Anyone else gets
 *               nothing, because the server refuses them. Never prints.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api } from "lwc";
import getLeftOff from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceCheckController.getLeftOff";
import { hoursText } from "c/deliveryHoursText";

const view = (rows) =>
    rows.map((r) => ({ key: `${r.workItemId}${r.reason}`, what: `${r.itemLabel}: ${hoursText(r.hours)}.`, reason: `${r.reason}.` }));

export default class DeliveryInvoiceLeftOff extends LightningElement {
    result = null;
    _documentId;

    @api
    get documentId() {
        return this._documentId;
    }
    set documentId(value) {
        this._documentId = value;
        this.refresh();
    }

    /** Asks again. The page calls it after something about the invoice changed. */
    @api
    async refresh() {
        const asked = this._documentId;
        this.result = null;
        if (!asked) {
            return;
        }
        try {
            const found = await getLeftOff({ documentId: asked });
            if (asked === this._documentId) {
                this.result = found;
            }
        } catch {
            // Not an admin: the server says no, and there is nothing to show.
            this.result = null;
        }
    }

    get isShown() {
        return Boolean(this.result && this.result.canCheck);
    }

    get hasRows() {
        return this.result.rows.length > 0;
    }

    get hasNotes() {
        return this.result.notes.length > 0;
    }

    get heading() {
        return this.hasRows
            ? `Not on this invoice: ${hoursText(this.result.hours)}`
            : "Nothing was left off. Every hour of this period is on the invoice.";
    }

    get viewRows() {
        return view(this.result.rows);
    }

    get viewNotes() {
        return view(this.result.notes);
    }
}
