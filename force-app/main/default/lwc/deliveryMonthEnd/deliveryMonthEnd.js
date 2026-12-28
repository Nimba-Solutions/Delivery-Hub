/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Month end in one place: for each client, do the approved hours
 *               and the invoice match, yes or no, and if not, why. Reads only.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement } from "lwc";
import getMonth from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceCheckController.getMonth";
import { hoursText, dayText, monthOptions, todayIso } from "c/deliveryHoursText";

const days = (r) => (!r.firstDay ? "" : r.firstDay === r.lastDay ? `, ${dayText(r.firstDay)}` : `, ${dayText(r.firstDay)} to ${dayText(r.lastDay)}`);
const line = (r, i) => ({
    key: `${r.workItemId}${r.reason}${i}`,
    text: `${r.itemLabel}: ${hoursText(r.hours)}${days(r)}. ${r.reason || "Approved"}${r.invoicedHours || r.invoicedHours === 0 ? `: the invoice has ${hoursText(r.invoicedHours)}` : ""}.`
});

export default class DeliveryMonthEnd extends LightningElement {
    monthOptions = monthOptions(-12, 0);
    // Early in a month, the one to close is the one before.
    month = this.monthOptions[Number(todayIso().slice(8)) <= 10 ? 1 : 0].value;
    result = null;
    isLoading = false;
    error = "";

    connectedCallback() {
        this.handleCheck();
    }

    get summary() {
        if (this.error) {
            return this.error;
        }
        if (!this.result) {
            return "Checking...";
        }
        const { matching, notMatching } = this.result;
        if (!this.hasAnything) {
            return "No hours and no invoices in this month.";
        }
        const count = (n, one, many) => `${n} ${n === 1 ? one : many}`;
        return `${count(matching, "client matches", "clients match")}, ${count(notMatching, "does not", "do not")}. This only reads; it changes nothing.`;
    }

    get hasAnything() {
        return Boolean(this.result && (this.result.clients.length || this.hasNoClient));
    }

    get hasNoClient() {
        return Boolean(this.result && this.result.noClient.length);
    }

    get noClientText() {
        return `${hoursText(this.result.noClientHours)} that no invoice can pick up. Set the client on the item.`;
    }

    get noClientRows() {
        return this.result.noClient.map(line);
    }

    get viewClients() {
        return this.result.clients.map((c) => ({
            ...c,
            key: c.clientId,
            answer: c.isMatch ? "Yes" : "No",
            answerClass: c.isMatch ? "yes" : "no",
            detail: `${hoursText(c.approvedHours)} approved, ${
                c.invoices.length ? `${c.invoicedHours} on ${c.invoices.join(" and ")}` : "no invoice yet"
            }.`,
            reasonRows: c.reasons.map(line),
            noteText: c.notes.length ? `Also: ${c.notes.map((r, i) => line(r, i).text).join(" ")}` : ""
        }));
    }

    handleMonth(event) {
        this.month = event.detail.value;
        return this.handleCheck();
    }

    async handleCheck() {
        const asked = this.month;
        this.isLoading = true;
        this.result = null;
        this.error = "";
        try {
            const found = await getMonth({ month: asked });
            if (asked === this.month) {
                this.result = found;
            }
        } catch (err) {
            this.error = (err && err.body && err.body.message) || "The check could not run. Press Check again.";
        } finally {
            this.isLoading = false;
        }
    }
}
