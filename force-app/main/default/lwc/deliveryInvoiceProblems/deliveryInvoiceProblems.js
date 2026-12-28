/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Automatic invoices that were not made, with the reason and a
 *               "Try again" button. Takes no room when all is well, or for
 *               someone the server refuses. Fires "made" when one is solved.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import getProblems from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceAttemptController.getProblems";
import tryAgain from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceAttemptController.tryAgain";
import { dayText } from "c/deliveryHoursText";

export default class DeliveryInvoiceProblems extends LightningElement {
    rows = [];
    isSaving = false;
    resultMessage = "";
    wiredResult;

    @wire(getProblems)
    wiredProblems(result) {
        this.wiredResult = result;
        this.rows = result.data || [];
    }

    get hasProblems() {
        return this.rows.length > 0;
    }

    get isShown() {
        return this.hasProblems || Boolean(this.resultMessage);
    }

    get summary() {
        return this.rows.length === 1 ? "1 needs a look." : `${this.rows.length} need a look.`;
    }

    get viewRows() {
        return this.rows.map((r) => ({ ...r, title: `${r.clientName}, ${dayText(r.periodStart)} to ${dayText(r.periodEnd)}` }));
    }

    async handleTryAgain(event) {
        const row = this.rows.find((r) => r.attemptId === event.currentTarget.dataset.id);
        this.isSaving = true;
        this.resultMessage = "";
        try {
            const problem = await tryAgain({ attemptId: row.attemptId });
            this.resultMessage = problem ? `${row.clientName}: still no invoice. ${problem}` : `${row.clientName}: solved. Refresh the list below to see the invoice.`;
            if (!problem) {
                this.dispatchEvent(new CustomEvent("made"));
            }
        } catch (err) {
            this.resultMessage = `${row.clientName}: still no invoice. ${(err && err.body && err.body.message) || "It stopped before it finished."}`;
        }
        await refreshApex(this.wiredResult);
        this.isSaving = false;
    }
}
