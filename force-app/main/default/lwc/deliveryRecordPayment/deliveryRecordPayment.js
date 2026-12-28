/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Form to record a payment on an invoice. The amount is plain
 *               text on purpose: a number box turns "1,5" into 15. Each form
 *               has a one-time key, so a double click records one payment.
 *               Fires "recorded" with where the invoice stands, or "cancel".
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api } from "lwc";
import recordPayment from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryPaymentController.recordPayment";
import { dollarsText, todayIso, isBadDate, DATE_HELP } from "c/deliveryHoursText";

// 400, 400.5, 400.50 or 1,400.50. Never 1,5 or 1.400,50.
const AMOUNT = /^\$?(\d+|\d{1,3}(,\d{3})+)(\.\d{1,2})?$/;

export default class DeliveryRecordPayment extends LightningElement {
    @api documentId;
    @api name;
    @api owed;
    today = todayIso();
    isSaving = false;
    formError = "";
    requestKey = `${Date.now()}-${Math.random().toString(36).slice(2)}`;

    get standing() {
        return `${dollarsText(this.owed)} is still owed on it.`;
    }

    handleCancel() {
        this.dispatchEvent(new CustomEvent("cancel"));
    }

    async handleRecord() {
        const typed = String(this._field("amount").value ?? "").trim();
        const day = this._field("day").value;
        if (!AMOUNT.test(typed)) {
            this.formError = "Enter the amount in dollars and cents, like 400.00. Nothing was recorded.";
            return;
        }
        if (isBadDate(this._field("day")) && !day) {
            this.formError = `${DATE_HELP} Nothing was recorded.`;
            return;
        }
        if (!day) {
            this.formError = "Enter the day the money arrived. Nothing was recorded.";
            return;
        }
        this.isSaving = true;
        this.formError = "";
        try {
            const standing = await recordPayment({
                documentId: this.documentId,
                amount: Number(typed.replace(/[$,]/g, "")),
                paymentDate: day,
                note: String(this._field("note").value ?? "").trim(),
                requestKey: this.requestKey
            });
            this.dispatchEvent(new CustomEvent("recorded", { detail: standing }));
        } catch (err) {
            this.formError = (err && err.body && err.body.message) || "It may not have been recorded. Close this and look at the payments before trying again.";
        } finally {
            this.isSaving = false;
        }
    }

    _field(name) {
        return this.template.querySelector(`[data-field="${name}"]`);
    }
}
