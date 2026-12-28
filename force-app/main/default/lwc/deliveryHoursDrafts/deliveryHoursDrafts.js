/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Suggested hours, drafted from the work itself. Each line can be
 *               accepted, changed or rejected; one press loads every good line.
 *               A line that was not loaded stays here with the reason.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import WORK_ITEM from "@salesforce/schema/WorkItem__c";
import ITEM_TITLE from "@salesforce/schema/WorkItem__c.BriefDescriptionTxt__c";
import getOpenDrafts from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.getOpenDrafts";
import acceptDrafts from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.acceptDrafts";
import saveDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.saveDraft";
import rejectDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.rejectDraft";
import { readHours, hoursText, lineText, dayText, isBadDate, DATE_HELP } from "c/deliveryHoursText";

const MAX_HOURS_A_DAY = 24;
const sum = (rows) => Math.round(rows.reduce((t, r) => t + (Number(r.hours) || 0), 0) * 100) / 100;

export default class DeliveryHoursDrafts extends LightningElement {
    workItemObject = WORK_ITEM.objectApiName;
    // People know an item by its title, not by its number.
    itemDisplay = { primaryField: ITEM_TITLE.fieldApiName, additionalFields: ["Name"] };
    itemMatching = { primaryField: { fieldPath: ITEM_TITLE.fieldApiName }, additionalFields: [{ fieldPath: "Name" }] };
    rows = [];
    total = 0;
    isLoaded = false;
    isSaving = false;
    errorMessage = "";
    resultMessage = "";
    overNotes = [];
    formError = "";
    editingId = null;
    editItemId = null;
    // Reasons found only while saving (such as a cap), kept until the line is touched again.
    refusals = {};
    wiredResult;

    @wire(getOpenDrafts)
    wiredDrafts(result) {
        this.wiredResult = result;
        if (result.data) {
            this.rows = result.data.rows;
            this.total = result.data.total;
            this.isLoaded = true;
            this.errorMessage = "";
        } else if (result.error) {
            this.rows = [];
            this.errorMessage = "The suggested hours could not be loaded. Refresh the page to try again.";
        }
    }

    get hasRows() {
        return this.rows.length > 0;
    }

    get summary() {
        if (!this.isLoaded) {
            return this.errorMessage ? "" : "Loading...";
        }
        if (!this.hasRows) {
            return "Nothing to look at. Suggestions made from the work show up here.";
        }
        const more = this.total > this.rows.length ? ` Showing the first ${this.rows.length} of ${this.total}.` : "";
        return `${lineText(this.rows.length)}, ${hoursText(sum(this.rows))}.${more} Private to you and your Salesforce administrator. Nothing counts until you accept it.`;
    }

    get viewRows() {
        return this.rows.map((r) => {
            const why = this.refusals[r.draftId] || r.reason || "";
            const isHeld = r.status === "held";
            return {
                ...r,
                title: `${r.itemLabel}, ${dayText(r.workDate)}: ${r.hours || r.hours === 0 ? hoursText(r.hours) : "no hours"}`,
                // The suggested text is the item's own name; no need to read it twice.
                extraText: r.description && !(r.itemLabel || "").endsWith(r.description) ? r.description : "",
                hoursInput: r.hours || r.hours === 0 ? String(r.hours) : "",
                why,
                whyLead: isHeld ? "Looks like hours already logged:" : r.status === "already" ? "Already loaded:" : "Not loaded:",
                isHeld,
                isReady: r.status === "ready" || r.status === "already",
                isEditing: this.editingId === r.draftId
            };
        });
    }

    get readyRows() {
        return this.rows.filter((r) => r.status === "ready" || r.status === "already");
    }

    get readyCount() {
        return this.readyRows.length;
    }

    get acceptAllLabel() {
        return `Accept ${this.readyCount === 1 ? "" : "all "}${lineText(this.readyCount)}, ${hoursText(sum(this.readyRows))}`;
    }

    handleRefresh() {
        this.refusals = {};
        this.resultMessage = "";
        this.overNotes = [];
        return refreshApex(this.wiredResult);
    }

    handleAcceptAll() {
        // Counted now: once loaded, the good lines leave the list.
        this._accept(this.readyRows.map((r) => r.draftId), false, this.total - this.readyCount);
    }

    handleAcceptOne(event) {
        this._accept([event.currentTarget.dataset.id], false);
    }

    handleLoadAnyway(event) {
        this._accept([event.currentTarget.dataset.id], true);
    }

    handleChange(event) {
        if (this._hasUnsaved()) {
            return;
        }
        this.editingId = event.currentTarget.dataset.id;
        this.editItemId = this.rows.find((r) => r.draftId === this.editingId).workItemId || null;
        this.formError = "";
    }

    handleItemChange(event) {
        this.editItemId = event.detail.recordId || null;
    }

    handleCancel() {
        this.editingId = null;
        this.editItemId = null;
        this.formError = "";
    }

    handleSave(event) {
        const draftId = event.currentTarget.dataset.id;
        const hours = readHours(this._field("hours").value);
        const text = String(this._field("text").value ?? "").trim();
        if (hours === null) {
            this.formError = "Enter hours in quarter steps with a point, like 1.5 or 2.25. Nothing was saved.";
            return;
        }
        if (hours > MAX_HOURS_A_DAY) {
            this.formError = "That is more than 24 hours in one day. Nothing was saved.";
            return;
        }
        if (text.length > 255) {
            this.formError = `What was done can hold 255 characters. This is ${text.length - 255} too many. Nothing was saved.`;
            return;
        }
        if (isBadDate(this._field("day"))) {
            this.formError = `${DATE_HELP} Nothing was saved.`;
            return;
        }
        const day = this._field("day").value || null;
        this._run(saveDraft({ draftId, workItemId: this.editItemId, workDate: day, hours, description: text }), () => {
            this.handleCancel();
            this._forget([draftId]);
            this._toast("Saved", "The line was changed.", "success");
        });
    }

    handleReject(event) {
        if (this._hasUnsaved()) {
            return;
        }
        const draftId = event.currentTarget.dataset.id;
        this._run(rejectDraft({ draftId }), () => {
            this._forget([draftId]);
            this._toast("Rejected", "No hours were logged for it.", "success");
        });
    }

    _accept(draftIds, evenIfTwin, leftBehind = 0) {
        if (this._hasUnsaved()) {
            return;
        }
        this.resultMessage = "";
        this.overNotes = [];
        this._run(acceptDrafts({ draftIds, evenIfTwin }), (r) => {
            this._forget(draftIds);
            this.refusals = { ...this.refusals, ...r.notLoaded };
            const parts = [`Loaded ${lineText(r.loadedLines)}, ${hoursText(r.loadedHours)}.`];
            if (r.alreadyLoaded) {
                parts.push(`${lineText(r.alreadyLoaded)} ${r.alreadyLoaded === 1 ? "was" : "were"} loaded before, so nothing was added for ${r.alreadyLoaded === 1 ? "it" : "them"}.`);
            }
            const left = Object.keys(r.notLoaded || {}).length;
            if (left) {
                parts.push(`${lineText(left)} ${left === 1 ? "was" : "were"} not loaded. The reason is next to ${left === 1 ? "it" : "each"}.`);
            }
            if (leftBehind) {
                parts.push(`${lineText(leftBehind)} ${leftBehind === 1 ? "is" : "are"} still in the list.`);
            }
            this.resultMessage = parts.join(" ");
            this.overNotes = r.overApproved || [];
            // On a long list the message above is off screen; this shows wherever the person is.
            const more = this.overNotes.length ? " Some work is past its approved hours. See the top of the list." : "";
            this._toast(r.loadedLines ? "Hours loaded" : "Nothing was loaded", this.resultMessage + more, more || left || !r.loadedLines ? "warning" : "success");
        });
    }

    _forget(draftIds) {
        const kept = { ...this.refusals };
        draftIds.forEach((id) => delete kept[id]);
        this.refusals = kept;
    }

    // Leaving an open form would drop what was typed, so say so instead.
    _hasUnsaved() {
        const row = this.rows.find((r) => r.draftId === this.editingId);
        if (!row) {
            return false;
        }
        const text = (v) => String(v ?? "").trim();
        const changed =
            text(this._field("hours").value) !== text(row.hours) ||
            text(this._field("text").value) !== text(row.description) ||
            text(this._field("day").value) !== text(row.workDate) ||
            (this.editItemId || null) !== (row.workItemId || null);
        if (changed) {
            this._toast("Nothing was changed", "You have unsaved typing in another line. Save or cancel that first.", "warning");
        }
        return changed;
    }

    _field(name) {
        return this.template.querySelector(`[data-field="${name}"]`);
    }

    _run(promise, onDone) {
        this.isSaving = true;
        return promise
            .then(onDone)
            .catch((err) => {
                const text = err && err.body && err.body.message;
                this._toast("Nothing was changed", text || "Refresh the page and try again.", "error");
            })
            .finally(() => {
                this.isSaving = false;
                return refreshApex(this.wiredResult);
            });
    }

    _toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
