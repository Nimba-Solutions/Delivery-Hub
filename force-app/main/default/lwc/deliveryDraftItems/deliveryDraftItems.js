/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Drafts made from a note, call or message, shown at the top of
 *               the Intake card. Each draft can be accepted, edited or
 *               rejected with a reason. Fires "draftcount" so the parent knows
 *               whether the Intake card is really empty.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import getOpenDrafts from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.getOpenDrafts";
import getSourceNote from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.getSourceNote";
import saveDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.saveDraft";
import acceptDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.acceptDraft";
import rejectDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.rejectDraft";

// Typed as text: a number field quietly turns "1,5" into 15.
const HOURS = /^(\d{1,4}(\.(0|00|25|5|50|75))?|\.(25|5|50|75))$/;
// Checked here, not with max-length: that cuts pasted text without a visible word.
const LIMITS = { title: ["The title", 100], details: ["Details", 32000], criteria: ["Finished when", 32000], reason: ["The reason", 255] };

export default class DeliveryDraftItems extends LightningElement {
    drafts = [];
    errorMessage = "";
    isSaving = false;
    editingId = null;
    rejectingId = null;
    openNoteKey = null;
    openPlanKey = null;
    noteText = "";
    formError = "";
    wiredResult;

    @wire(getOpenDrafts)
    wiredDrafts(result) {
        this.wiredResult = result;
        if (result.data) {
            this.drafts = result.data;
            this.errorMessage = "";
            this.dispatchEvent(new CustomEvent("draftcount", { detail: result.data.length }));
        } else if (result.error) {
            this.drafts = [];
            this.errorMessage = "Your drafts could not be loaded. Refresh the page to try again.";
        }
    }

    /** Re-reads the drafts. Called by the Intake card's Refresh button. */
    @api refresh() {
        return refreshApex(this.wiredResult);
    }

    get hasDrafts() {
        return this.drafts.length > 0;
    }

    // One section per note, in the order Apex returned them.
    get groups() {
        const byKey = new Map();
        this.drafts.forEach((d) => {
            const key = d.batchKey || d.draftId;
            if (!byKey.has(key)) {
                byKey.set(key, { key, noteId: null, sourceLabel: d.sourceLabel, rows: [] });
            }
            if (d.hasNote && !byKey.get(key).noteId) {
                byKey.get(key).noteId = d.draftId;
            }
            const hours = d.estimatedHours;
            byKey.get(key).rows.push({
                ...d,
                // A message from someone else is not the reader's own words.
                quoteLead: !d.nextStep ? "You said:" : /^(Email|Slack)/.test(d.sourceLabel || "") ? "They wrote:" : "They said:",
                hoursInput: hours || hours === 0 ? String(hours) : "",
                hoursDisplay: hours || hours === 0 ? `${hours} ${hours === 1 ? "hour" : "hours"}` : "",
                waitsOnDisplay: d.waitsOn && d.waitsOn.length ? d.waitsOn.join(", ") : "nothing",
                isEditing: this.editingId === d.draftId,
                isRejecting: this.rejectingId === d.draftId
            });
        });
        return [...byKey.values()].map((g) => {
            const noun = g.rows.length === 1 ? "draft" : "drafts";
            const isNoteOpen = this.openNoteKey === g.key;
            const isPlanOpen = this.openPlanKey === g.key;
            return {
                ...g,
                title: `${g.rows.length} ${noun}${g.sourceLabel ? ` from: ${g.sourceLabel}` : ""}`,
                canPlan: g.rows.length > 1,
                isPlanOpen,
                planLabel: isPlanOpen ? "Close the plan" : "Make these one project",
                isNoteOpen,
                noteLabel: isNoteOpen ? "Hide the note" : "Read the whole note"
            };
        });
    }

    handleEdit(event) {
        if (this._hasUnsaved()) {
            return;
        }
        this.formError = "";
        this.editingId = event.currentTarget.dataset.id;
        this.rejectingId = null;
    }

    handleReject(event) {
        if (this._hasUnsaved()) {
            return;
        }
        this.formError = "";
        this.rejectingId = event.currentTarget.dataset.id;
        this.editingId = null;
    }

    handleCancel() {
        this.editingId = null;
        this.rejectingId = null;
        this.formError = "";
    }

    handleAccept(event) {
        if (this._hasUnsaved()) {
            return;
        }
        const id = event.currentTarget.dataset.id;
        const row = this.drafts.find((d) => d.draftId === id);
        const stillDrafts = (row && row.waitsOnDrafts) || [];
        const extra = stillDrafts.length ? ` It waits on ${stillDrafts.join(" and ")}, still a draft. They get linked when you accept that too.` : "";
        this._run(acceptDraft({ draftId: id }), "Accepted", `It's on your list, ready for sizing.${extra}`);
    }

    handleSave(event) {
        const title = this._field("title");
        if (!title.reportValidity()) {
            return;
        }
        const tooLong = this._tooLong();
        if (tooLong) {
            this.formError = `${tooLong} Nothing was saved.`;
            return;
        }
        const hours = String(this._field("hours").value ?? "").trim();
        if (hours && !HOURS.test(hours)) {
            this.formError = "Enter hours in quarter steps with a point, like 1.5 or 2.25, up to 9999. Nothing was saved.";
            return;
        }
        this.formError = "";
        this._run(
            saveDraft({
                draftId: event.currentTarget.dataset.id,
                briefDescription: title.value,
                details: this._field("details").value,
                acceptanceCriteria: this._field("criteria").value,
                estimatedHours: hours ? Number(hours) : null
            }),
            "Saved",
            "The draft was updated."
        );
    }

    handleConfirmReject(event) {
        const reason = this._field("reason");
        // Own message below the buttons: the field's built-in one appears on blur, moves the button and swallows the click.
        if (!reason.value || !reason.value.trim()) {
            this.formError = "Say why, so it isn't drafted again.";
            return;
        }
        const tooLong = this._tooLong();
        if (tooLong) {
            this.formError = `${tooLong} Nothing was rejected.`;
            return;
        }
        this._run(rejectDraft({ draftId: event.currentTarget.dataset.id, reason: reason.value }), "Rejected", "The reason was kept.");
    }

    handleTogglePlan(event) {
        const { key } = event.currentTarget.dataset;
        this.openPlanKey = this.openPlanKey === key ? null : key;
    }

    handlePlanCreated() {
        this._toast("Created", "The project is on the timeline, with these drafts as its steps.", "success");
        this.openPlanKey = null;
        return refreshApex(this.wiredResult);
    }

    handleToggleNote(event) {
        const { key, id } = event.currentTarget.dataset;
        if (this.openNoteKey === key) {
            this.openNoteKey = null;
            return;
        }
        this.noteText = "Loading...";
        this.openNoteKey = key;
        getSourceNote({ draftId: id })
            .then((text) => {
                this.noteText = text || "No note was kept for these drafts.";
            })
            .catch(() => {
                this.noteText = "The note could not be loaded.";
            });
    }

    // Says which box is over its limit and by how much; empty when all fit.
    _tooLong() {
        for (const [name, [label, max]] of Object.entries(LIMITS)) {
            const field = this._field(name);
            const size = field ? String(field.value ?? "").trim().length : 0;
            if (size > max) {
                return `${label} can hold ${max} characters. This is ${size - max} too many.`;
            }
        }
        return "";
    }

    // Moving to another draft closes the open form, so say so instead of dropping what was typed.
    _hasUnsaved() {
        const text = (v) => String(v ?? "").trim();
        const openId = this.editingId || this.rejectingId;
        const row = this.drafts.find((d) => d.draftId === openId);
        if (!row) {
            return false;
        }
        const was = { title: row.briefDescription, details: row.details, criteria: row.acceptanceCriteria, hours: row.estimatedHours, reason: "" };
        const changed = Object.keys(was).some((name) => {
            const field = this._field(name);
            return field && text(field.value) !== text(was[name]);
        });
        if (changed) {
            this._toast("Nothing was changed", `You have unsaved typing in "${row.briefDescription}". Finish or cancel that first.`, "warning");
        }
        return changed;
    }

    _field(name) {
        return this.template.querySelector(`[data-field="${name}"]`);
    }

    _run(promise, title, message) {
        this.isSaving = true;
        promise
            .then(() => {
                this.handleCancel();
                this._toast(title, message, "success");
            })
            .catch((err) => {
                const text = err && err.body && err.body.message;
                this._toast("Nothing was changed", text || "Refresh the page and try again.", "error");
            })
            .finally(() => {
                this.isSaving = false;
                refreshApex(this.wiredResult);
            });
    }

    _toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
