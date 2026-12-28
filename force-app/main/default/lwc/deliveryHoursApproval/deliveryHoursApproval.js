/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Hours with no approval mark: approve them per item or all at
 *               once, then turn on "bill only approved hours". The server
 *               refuses the switch while unmarked hours are left.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import getUnmarked from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursApprovalController.getUnmarked";
import approveUnmarked from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursApprovalController.approveUnmarked";
import setApprovedOnly from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursApprovalController.setApprovedOnly";
import { hoursText, lineText, dayText } from "c/deliveryHoursText";

const messageOf = (err) => (err && err.body && err.body.message) || "Refresh the page and try again.";

export default class DeliveryHoursApproval extends LightningElement {
    data = null;
    isSaving = false;
    loadError = "";
    resultMessage = "";
    switchError = "";
    wiredResult;

    @wire(getUnmarked)
    wiredUnmarked(result) {
        this.wiredResult = result;
        if (result.data) {
            this.data = result.data;
            this.loadError = "";
        } else if (result.error) {
            this.data = null;
            this.loadError = "These hours could not be loaded. Refresh the page to try again.";
        }
    }

    get isLoaded() {
        return this.data !== null;
    }

    get hasRows() {
        return this.isLoaded && this.data.rows.length > 0;
    }

    get summary() {
        if (!this.isLoaded) {
            return this.loadError || "Loading...";
        }
        if (!this.hasRows) {
            return "None. No hours are missing an approval mark.";
        }
        return `${lineText(this.data.lines)}, ${hoursText(this.data.hours)}. ${
            this.data.approvedOnly ? "They stay off invoices until you approve them." : "Unless they were put off, they are billed today as if approved."
        }`;
    }

    get viewRows() {
        return this.data.rows.map((r) => ({
            ...r,
            detail: [
                r.clientName || "No client",
                `${lineText(r.lines)}, ${hoursText(r.hours)}`,
                r.firstDay === r.lastDay ? dayText(r.firstDay) : `${dayText(r.firstDay)} to ${dayText(r.lastDay)}`
            ].join(". ")
        }));
    }

    get approveAllLabel() {
        return `Approve ${this.data.lines === 1 ? "" : "all "}${lineText(this.data.lines)}, ${hoursText(this.data.hours)}`;
    }

    get switchState() {
        return this.data.approvedOnly ? "On" : "Off";
    }

    get switchText() {
        if (this.data.approvedOnly) {
            return "Hours with no approval mark stay off invoices and are listed above.";
        }
        return this.hasRows
            ? `Hours with no mark are billed. Approve the ${hoursText(this.data.hours)} above first, or they would drop off the next invoice.`
            : "Hours with no mark are billed. There are none, so turning this on changes nothing on today's invoices.";
    }

    get switchLabel() {
        return this.data.approvedOnly ? "Turn off" : "Turn on";
    }

    handleRefresh() {
        this.resultMessage = "";
        this.switchError = "";
        return refreshApex(this.wiredResult);
    }

    handleApproveItem(event) {
        return this._approve(event.currentTarget.dataset.id || null, false);
    }

    handleApproveAll() {
        return this._approve(null, true);
    }

    async handleSwitch() {
        this.isSaving = true;
        this.switchError = "";
        this.resultMessage = "";
        try {
            await setApprovedOnly({ turnOn: !this.data.approvedOnly });
        } catch (err) {
            this.switchError = messageOf(err);
        }
        await this._reload();
    }

    // The server approves a batch at a time; keep going until all that was on screen is done.
    async _approve(workItemId, everything) {
        this.isSaving = true;
        this.switchError = "";
        this.resultMessage = "";
        const { asOf } = this.data;
        let lines = 0;
        let hours = 0;
        let problem = "";
        try {
            let left = 1;
            while (left > 0) {
                // eslint-disable-next-line no-await-in-loop
                const r = await approveUnmarked({ workItemId, everything, asOf });
                lines += r.lines;
                hours += r.hours;
                left = r.lines ? r.left : 0;
            }
        } catch (err) {
            problem = ` Stopped there: ${messageOf(err)}`;
        }
        this.resultMessage = `Approved ${lineText(lines)}, ${hoursText(Math.round(hours * 100) / 100)}.${problem}`;
        await this._reload();
    }

    async _reload() {
        await refreshApex(this.wiredResult);
        this.isSaving = false;
    }
}
