/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Pending work-approval queue card for DH Home (PR2 of the
 *               work-approval queue). Wires
 *               DeliveryWorkApprovalService.getPendingForApprover and renders
 *               each Offer-Sent WorkRequest__c with inline Approve /
 *               Approve-with-change / Decline actions, plus row checkboxes +
 *               select-all feeding a bulk "Approve selected (N)" action
 *               (approveMany — spec §6a) that toasts the approved/failed
 *               counts from BulkApproveResultDTO. After any decision the
 *               wire is refreshed and a toast confirms the outcome using OUR
 *               labels (AuraHandledException messages come back generic inside
 *               the managed package). Clicking the item name navigates to the
 *               WorkItem__c record via NavigationMixin + @salesforce/schema so
 *               the object API name stays namespace-safe. Rows carrying a
 *               latestProposalNote (proposeEstimate's reasoning comment)
 *               expose an expandable "Why this estimate" line under the row
 *               (item 9 — the estimate haggle on the record).
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, wire } from "lwc";
import { NavigationMixin, CurrentPageReference } from "lightning/navigation";
import { refreshApex } from "@salesforce/apex";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import { HOURS_HELP, hoursText, readHours } from "c/deliveryHoursText";
import WORK_ITEM_OBJECT from "@salesforce/schema/WorkItem__c";
import findShortfalls from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryApprovalCheckController.findShortfalls";
import getPendingForApprover from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkApprovalService.getPendingForApprover";
import approveApex from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkApprovalService.approve";
import approveManyApex from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkApprovalService.approveMany";
import declineApex from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkApprovalService.decline";
import sendToBacklogApex from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkApprovalService.sendToBacklog";
import getHiddenHomeComponents from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHomeVisibilityController.getHiddenHomeComponents";

const MS_PER_DAY = 86400000;
const MODE_CHANGE = "change";
const MODE_DECLINE = "decline";
const BULK = "bulk";
// Tells the other cards on the page that hours or stages may have changed.
const DECIDED = "deliveryhubdecided";
// This component's key in the Home-visibility map (matches its LWC folder name).
const HOME_COMPONENT_KEY = "deliveryApprovalQueue";

export default class DeliveryApprovalQueue extends NavigationMixin(LightningElement) {
    // ── Home-page visibility (admin-toggleable, default = shown) ──
    // Hides ONLY on the Delivery Hub app Home page when an admin toggles it
    // off in Settings. Everywhere else this component always renders.
    @wire(CurrentPageReference) _homePageRef;
    @wire(getHiddenHomeComponents) _hiddenHomeComponents;

    get isOnHomePage() {
        const ref = this._homePageRef;
        if (!ref) {
            return false;
        }
        const attrs = ref.attributes || {};
        if (ref.type === "standard__namedPage" && attrs.pageName === "home") {
            return true;
        }
        const url = attrs.url
            || (typeof window !== "undefined" && window.location ? window.location.pathname : "");
        return typeof url === "string" && url.indexOf("/lightning/page/home") !== -1;
    }

    get isHiddenOnHome() {
        if (!this.isOnHomePage) {
            return false;
        }
        const map = this._hiddenHomeComponents && this._hiddenHomeComponents.data;
        return !!(map && map[HOME_COMPONENT_KEY] === true);
    }

    get isNotHiddenOnHome() {
        return !this.isHiddenOnHome;
    }

    pendingRaw = [];
    errorMessage = "";
    isLoading = true;
    isSaving = false;

    // Bulk selection: request ids ticked for "Approve selected".
    selectedIds = [];

    // One inline panel open at a time: the row + which panel.
    activeRequestId = null;
    activeMode = "";
    draftHours = null;
    draftNote = "";
    draftReason = "";

    // Approving would leave work over its hours: { key: request id or BULK, text, go }. Asked before, not after.
    pendingWarning = null;

    // Rows whose "why this estimate" proposal note is expanded.
    expandedNoteIds = [];

    wiredResult;

    @wire(getPendingForApprover, { userId: null })
    wiredPending(result) {
        this.wiredResult = result;
        if (result.data) {
            this.pendingRaw = result.data;
            this.errorMessage = "";
            this.isLoading = false;
        } else if (result.error) {
            this.errorMessage = this._errorText(result.error, "Unable to load the approval queue.");
            this.pendingRaw = [];
            this.isLoading = false;
        }
    }

    // ── Row shaping (templates can't do ternaries — precompute) ──

    get rows() {
        return this.pendingRaw.map((dto) => this._shapeRow(dto));
    }

    // Queue grouped by parent (epic). Each section carries its own rows, a
    // header summary, and an "Approve all in this epic" action that reuses the
    // bulk-approve path. Items without a parent collect in an "Ungrouped"
    // section that always sorts last. Section order otherwise follows first
    // appearance in the oldest-first feed, so the longest-waiting epic leads.
    get sections() {
        const UNGROUPED = "__ungrouped__";
        const order = [];
        const byKey = new Map();
        for (const dto of this.pendingRaw) {
            const key = dto.parentWorkItemId || UNGROUPED;
            if (!byKey.has(key)) {
                order.push(key);
                byKey.set(key, {
                    key,
                    hasParent: Boolean(dto.parentWorkItemId),
                    parentWorkItemId: dto.parentWorkItemId || null,
                    title: dto.parentWorkItemId ? dto.parentLabel || "(epic)" : "Ungrouped",
                    rows: [],
                    count: 0,
                    totalHours: 0
                });
            }
            const group = byKey.get(key);
            group.rows.push(this._shapeRow(dto));
            group.count += 1;
            group.totalHours += dto.quotedHours || 0;
        }
        const sorted = order.sort((a, b) => {
            if (a === UNGROUPED) return 1;
            if (b === UNGROUPED) return -1;
            return 0;
        });
        return sorted.map((key) => {
            const group = byKey.get(key);
            return {
                ...group,
                warning: this.pendingWarning && this.pendingWarning.key === key ? this.pendingWarning.text : "",
                countDisplay: `${group.count} ${group.count === 1 ? "item" : "items"}`,
                hoursDisplay: `${this._formatHours(group.totalHours)}h`,
                approveAllLabel: `Approve all (${group.count})`,
                isApproveAllDisabled: this.isSaving
            };
        });
    }

    _shapeRow(dto) {
        const isActive = dto.requestId === this.activeRequestId;
        const hasProposalNote = Boolean(dto.latestProposalNote);
        const isProposalOpen = hasProposalNote && this.expandedNoteIds.includes(dto.requestId);
        return {
            key: dto.requestId,
            workItemId: dto.workItemId,
            label: dto.workItemLabel || dto.workItemName || "(unnamed item)",
            quotedDisplay: dto.requestedIncrease > 0
                ? `${this._formatHours(dto.quotedHours)}h extra, on top of ${this._formatHours(dto.approvedHours)}h approved. ${Number(dto.loggedHours) || 0}h used`
                : `${this._formatHours(dto.quotedHours)}h quoted`,
            reasonDisplay: dto.requestReason ? `Why: ${dto.requestReason}` : "",
            hasIncrease: dto.requestedIncrease > 0,
            increaseBadge: `increase +${this._formatHours(dto.requestedIncrease)}h`,
            ageDisplay: this._ageDisplay(dto.submittedAt),
            isSelected: this.selectedIds.includes(dto.requestId),
            isChangeOpen: isActive && this.activeMode === MODE_CHANGE,
            warning: this.pendingWarning && this.pendingWarning.key === dto.requestId ? this.pendingWarning.text : "",
            isDeclineOpen: isActive && this.activeMode === MODE_DECLINE,
            hasProposalNote,
            isProposalOpen,
            proposalNote: dto.latestProposalNote || "",
            proposalToggleLabel: isProposalOpen
                ? "Hide why this estimate"
                : "Why this estimate"
        };
    }

    // ── State flags ──────────────────────────────────────────────

    get hasRows() {
        return !this.isLoading && !this.errorMessage && this.pendingRaw.length > 0;
    }

    get isEmpty() {
        return !this.isLoading && !this.errorMessage && this.pendingRaw.length === 0;
    }

    get hasError() {
        return !this.isLoading && this.errorMessage.length > 0;
    }

    // ── Bulk selection (templates can't do ternaries — getters) ──

    get selectedCount() {
        return this._selectedPendingIds().length;
    }

    get bulkApproveLabel() {
        return `Approve selected (${this.selectedCount})`;
    }

    get isBulkApproveDisabled() {
        return this.isSaving || this.selectedCount === 0;
    }

    get isAllSelected() {
        return this.pendingRaw.length > 0 && this.selectedCount === this.pendingRaw.length;
    }

    // ── Headline numbers ─────────────────────────────────────────

    get pendingCountDisplay() {
        return this.pendingRaw.length;
    }

    get totalQuotedDisplay() {
        let total = 0;
        for (const dto of this.pendingRaw) {
            total += dto.quotedHours || 0;
        }
        return this._formatHours(total);
    }

    // ── Navigation ───────────────────────────────────────────────

    handleItemClick(event) {
        const workItemId = event.currentTarget.dataset.workItemId;
        if (!workItemId) {
            return;
        }
        this[NavigationMixin.Navigate]({
            type: "standard__recordPage",
            attributes: {
                recordId: workItemId,
                objectApiName: WORK_ITEM_OBJECT.objectApiName,
                actionName: "view"
            }
        });
    }

    // ── Bulk selection actions ───────────────────────────────────

    handleRowSelect(event) {
        const requestId = event.target.dataset.requestId;
        if (!requestId) {
            return;
        }
        const next = this.selectedIds.filter((id) => id !== requestId);
        if (event.target.checked) {
            next.push(requestId);
        }
        this.selectedIds = next;
        this.pendingWarning = null;
    }

    handleSelectAll(event) {
        this.pendingWarning = null;
        this.selectedIds = event.target.checked
            ? this.pendingRaw.map((dto) => dto.requestId)
            : [];
    }

    handleBulkApprove() {
        this._approveIds(this._selectedPendingIds(), BULK);
    }

    // Approve every pending request under one epic section in a single bulk
    // call — the section's ids are derived live from the feed so a row decided
    // elsewhere (and refreshed away) is never re-submitted.
    handleApproveSection(event) {
        const sectionKey = event.currentTarget.dataset.sectionKey;
        if (!sectionKey) {
            return;
        }
        const ids = this.pendingRaw
            .filter((dto) => (dto.parentWorkItemId || "__ungrouped__") === sectionKey)
            .map((dto) => dto.requestId);
        this._approveIds(ids, sectionKey);
    }

    get bulkWarning() {
        return this.pendingWarning && this.pendingWarning.key === BULK ? this.pendingWarning.text : "";
    }

    // Asks the server right before saving; the page can be older than the hours. Runs `go`, or shows the warning.
    _askFirst(key, ids, hours, go) {
        this.isSaving = true;
        findShortfalls({ requestIds: ids, approvedHours: hours })
            .then((short) => {
                this.isSaving = false;
                if (!short || !short.length) {
                    go();
                    return;
                }
                this.pendingWarning = { key, text: this._warningText(short), go };
            })
            .catch((err) => {
                this.isSaving = false;
                this._toast("Nothing was approved", this._errorText(err, "The hours could not be checked. Try again."), "error");
            });
    }

    _warningText(short) {
        if (short.length > 1 || this.pendingRaw.length === 0) {
            return `More hours are already used than you would approve on: ${short.map((s) => s.itemLabel).join(", ")}. They stay over.`;
        }
        const [s] = short;
        const used = `${hoursText(s.usedHours)} ${Number(s.usedHours) === 1 ? "is" : "are"} already used`;
        return `${s.itemLabel}: ${used}. Approving ${hoursText(s.approvingHours)}${s.isExtra ? " extra" : ""} leaves this ${hoursText(s.overHours)} over.`;
    }

    handleApproveAnyway() {
        const { go } = this.pendingWarning || {};
        this.pendingWarning = null;
        if (go) {
            go();
        }
    }

    handleChangeNumber(event) {
        this._openInline(event.currentTarget.dataset.requestId, MODE_CHANGE);
    }

    _approveIds(ids, key) {
        if (ids.length === 0 || this.isSaving) {
            return;
        }
        this._closeInline();
        this._askFirst(key, ids, null, () => this._sendApprovals(ids));
    }

    _sendApprovals(ids) {
        this.isSaving = true;
        approveManyApex({ workRequestIds: ids, note: null })
            .then((result) => {
                this.isSaving = false;
                this.selectedIds = [];
                this._closeInline();
                this._toastBulkOutcome(result);
                window.dispatchEvent(new CustomEvent(DECIDED));
                return refreshApex(this.wiredResult);
            })
            .catch((err) => {
                this.isSaving = false;
                this._toast(
                    "Bulk approve failed",
                    this._errorText(err, "The selected requests could not be approved."),
                    "error"
                );
            });
    }

    // ── Decision actions ─────────────────────────────────────────

    handleApprove(event) {
        const requestId = event.currentTarget.dataset.requestId;
        if (!requestId || this.isSaving) {
            return;
        }
        this._closeInline();
        this._askFirst(requestId, [requestId], null, () =>
            this._decide(
                approveApex({ workRequestId: requestId, approvedHours: null, note: null }),
                "Approved",
                `${this._labelOf(requestId)}: approved at the quoted hours.`
            )
        );
    }

    handleOpenChange(event) {
        this._openInline(event.currentTarget.dataset.requestId, MODE_CHANGE);
    }

    handleOpenDecline(event) {
        this._openInline(event.currentTarget.dataset.requestId, MODE_DECLINE);
    }

    // "Not now": one click, no reason required. The item moves to Backlog
    // (or, for a budget increase on in-flight work, only the ask stands down).
    handleBacklog(event) {
        const requestId = event.currentTarget.dataset.requestId;
        if (!requestId || this.isSaving) {
            return;
        }
        this._decide(
            sendToBacklogApex({ workRequestId: requestId, note: null }),
            "Moved to Backlog",
            this._isExtra(requestId)
                ? `${this._labelOf(requestId)}: no extra hours for now. The work already approved carries on.`
                : `${this._labelOf(requestId)}: back in Backlog to revisit later.`
        );
    }

    handleCancelInline() {
        this._closeInline();
    }

    handleHoursChange(event) {
        this.draftHours = event.target.value;
        this.pendingWarning = null;
    }

    handleNoteChange(event) {
        this.draftNote = event.target.value;
        this.pendingWarning = null;
    }

    handleReasonChange(event) {
        this.draftReason = event.target.value;
    }

    handleConfirmChange(event) {
        const requestId = event.currentTarget.dataset.requestId;
        const hours = readHours(this.draftHours);
        if (!hours) {
            this._toast("Enter the approved hours", `${HOURS_HELP} Nothing was approved.`, "error");
            return;
        }
        const note = (this.draftNote || "").trim();
        this._askFirst(requestId, [requestId], hours, () =>
            this._decide(
                approveApex({ workRequestId: requestId, approvedHours: hours, note: note.length > 0 ? note : null }),
                "Approved with change",
                `${this._labelOf(requestId)}: approved at ${this._formatHours(hours)}h.`
            )
        );
    }

    handleConfirmDecline(event) {
        const requestId = event.currentTarget.dataset.requestId;
        const reason = (this.draftReason || "").trim();
        if (reason.length === 0) {
            this._toast("Enter a reason", "A decline reason is required.", "error");
            return;
        }
        this._decide(
            declineApex({ workRequestId: requestId, reason }),
            "Declined",
            this._isExtra(requestId)
                ? `${this._labelOf(requestId)}: no extra hours. The work already approved carries on.`
                : `${this._labelOf(requestId)}: declined.`
        );
    }

    handleRefresh() {
        if (this.wiredResult) {
            refreshApex(this.wiredResult);
        }
    }

    // ── Proposal note ("why this estimate") ──────────────────────

    handleToggleProposalNote(event) {
        const requestId = event.currentTarget.dataset.requestId;
        if (!requestId) {
            return;
        }
        const next = this.expandedNoteIds.filter((id) => id !== requestId);
        if (next.length === this.expandedNoteIds.length) {
            next.push(requestId);
        }
        this.expandedNoteIds = next;
    }

    // ── Internals ────────────────────────────────────────────────

    // Selected ids still present in the pending feed — stale selections
    // (rows decided elsewhere then refreshed away) never reach apex.
    _selectedPendingIds() {
        const pending = new Set(this.pendingRaw.map((dto) => dto.requestId));
        return this.selectedIds.filter((id) => pending.has(id));
    }

    _toastBulkOutcome(result) {
        const approved = result && result.approvedIds ? result.approvedIds.length : 0;
        const failed = result && result.failures ? result.failures.length : 0;
        if (failed === 0) {
            const noun = approved === 1 ? "request" : "requests";
            this._toast(
                "Approved",
                `${approved} ${noun} approved at the quoted hours.${this._names(result.approvedIds)}`,
                "success"
            );
        } else if (approved === 0) {
            this._toast(
                "Bulk approve failed",
                `0 approved, ${failed} failed.`,
                "error"
            );
        } else {
            this._toast(
                "Partially approved",
                `${approved} approved, ${failed} failed.`,
                "warning"
            );
        }
    }

    _names(ids) {
        const names = (ids || []).map((id) => this._labelOf(id));
        const more = names.length > 3 ? ` and ${names.length - 3} more` : "";
        return names.length ? ` ${names.slice(0, 3).join(", ")}${more}.` : "";
    }

    // Salesforce drops a message identical to one still on screen, so each names its item.
    _labelOf(requestId) {
        const row = this.pendingRaw.find((dto) => dto.requestId === requestId);
        return (row && (row.workItemLabel || row.workItemName)) || "The request";
    }

    _isExtra(requestId) {
        const row = this.pendingRaw.find((dto) => dto.requestId === requestId);
        return Boolean(row && row.requestedIncrease > 0);
    }

    _openInline(requestId, mode) {
        if (!requestId) {
            return;
        }
        this.activeRequestId = requestId;
        this.activeMode = mode;
        this.pendingWarning = null;
        this.draftHours = null;
        this.draftNote = "";
        this.draftReason = "";
    }

    _closeInline() {
        this.pendingWarning = null;
        this.activeRequestId = null;
        this.activeMode = "";
        this.draftHours = null;
        this.draftNote = "";
        this.draftReason = "";
    }

    _decide(apexPromise, successTitle, successMessage) {
        this.isSaving = true;
        apexPromise
            .then(() => {
                this.isSaving = false;
                this._closeInline();
                this._toast(successTitle, successMessage, "success");
                window.dispatchEvent(new CustomEvent(DECIDED));
                return refreshApex(this.wiredResult);
            })
            .catch((err) => {
                this.isSaving = false;
                this._toast(
                    "Decision failed",
                    this._errorText(err, "The decision could not be recorded."),
                    "error"
                );
            });
    }

    _toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    _errorText(err, fallback) {
        // Display-only: managed-package AuraHandledException messages are
        // generic, so never branch on the text — just surface it when present.
        if (err && err.body && err.body.message) {
            return err.body.message;
        }
        return fallback;
    }

    _ageDisplay(submittedAt) {
        if (!submittedAt) {
            return "";
        }
        const submitted = new Date(submittedAt).getTime();
        if (!Number.isFinite(submitted)) {
            return "";
        }
        const days = Math.max(0, Math.floor((Date.now() - submitted) / MS_PER_DAY));
        if (days === 0) {
            return "in queue today";
        }
        if (days === 1) {
            return "1 day in queue";
        }
        return `${days} days in queue`;
    }

    _formatHours(value) {
        if (value === null || value === undefined) {
            return "0";
        }
        const num = Number(value);
        if (!Number.isFinite(num)) {
            return "0";
        }
        if (Math.abs(num) >= 100) {
            return num.toFixed(0);
        }
        if (Math.abs(num) >= 10) {
            return num.toFixed(1);
        }
        return num.toFixed(2);
    }
}
