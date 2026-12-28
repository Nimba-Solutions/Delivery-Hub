/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Close-out queue card for the workspace "Close Outs" tab — the
 *               back of the pipeline. Wires
 *               DeliveryTriageController.getCloseOutItems and renders each
 *               WorkItem sitting in 'Deployed to Prod' awaiting the triager's
 *               verification, with row checkboxes + select-all feeding a bulk
 *               "Mark Done (N)" action and a per-row "Mark Done", both calling
 *               DeliveryTriageController.markDone imperatively (mutations are
 *               non-cacheable, never @wired). After any decision the wire is
 *               refreshed and a toast confirms the outcome using OUR labels
 *               (AuraHandledException messages come back generic inside the
 *               managed package). A header "Open full report" button links to
 *               the Deployed-to-Prod-Awaiting-Verification report via the id
 *               the controller resolves by DeveloperName (namespace-safe); the
 *               button is disabled when the report is absent in the org.
 *               Clicking an item name navigates to the WorkItem__c record via
 *               NavigationMixin + @salesforce/schema so the object API name
 *               stays namespace-safe.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, wire } from "lwc";
import { NavigationMixin, CurrentPageReference } from "lightning/navigation";
import { refreshApex } from "@salesforce/apex";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import WORK_ITEM_OBJECT from "@salesforce/schema/WorkItem__c";
import getCloseOutItems from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryTriageController.getCloseOutItems";
import getCloseOutReportId from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryTriageController.getCloseOutReportId";
import markDoneApex from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryTriageController.markDone";
import sendBackApex from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryTriageController.sendBack";
import getHiddenHomeComponents from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHomeVisibilityController.getHiddenHomeComponents";

const MS_PER_DAY = 86400000;
const REASON_MAX = 255;
const HOME_COMPONENT_KEY = "deliveryCloseOutQueue";

export default class DeliveryCloseOutQueue extends NavigationMixin(LightningElement) {
    itemsRaw = [];
    errorMessage = "";
    isLoading = true;
    isSaving = false;
    reportId = "";

    // Work item ids ticked for "Mark Done".
    selectedIds = [];

    // The row whose "send it back" form is open.
    sendingBackId = null;
    sendBackReason = "";
    sendBackError = "";

    wiredResult;

    // Home-page visibility: this card also lives on the Home FlexiPage (under
    // Intake). When its HideHome setting is set, self-hide on Home only — it
    // stays visible on the workspace "Close Outs" tab regardless.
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

    @wire(getCloseOutItems)
    wiredItems(result) {
        this.wiredResult = result;
        if (result.data) {
            this.itemsRaw = result.data;
            this.errorMessage = "";
            this.isLoading = false;
        } else if (result.error) {
            this.errorMessage = this._errorText(result.error, "Unable to load the close-out queue.");
            this.itemsRaw = [];
            this.isLoading = false;
        }
    }

    @wire(getCloseOutReportId)
    wiredReportId({ data }) {
        if (data) {
            this.reportId = data;
        }
    }

    // ── Row shaping (templates can't do ternaries — precompute) ──

    get rows() {
        return this.itemsRaw.map((dto) => ({
            key: dto.workItemId,
            workItemId: dto.workItemId,
            name: dto.name || "(unnamed item)",
            briefDescription: dto.briefDescription || "",
            hasBrief: Boolean(dto.briefDescription),
            waitingDisplay: this._ageDisplay(dto.stageEnteredAt),
            developerDisplay: dto.developerName || "Unassigned",
            isSelected: this.selectedIds.includes(dto.workItemId),
            isSendingBack: this.sendingBackId === dto.workItemId
        }));
    }

    // ── State flags ──────────────────────────────────────────────

    get hasRows() {
        return !this.isLoading && !this.errorMessage && this.itemsRaw.length > 0;
    }

    get isEmpty() {
        return !this.isLoading && !this.errorMessage && this.itemsRaw.length === 0;
    }

    get hasError() {
        return !this.isLoading && this.errorMessage.length > 0;
    }

    get hasReport() {
        return Boolean(this.reportId);
    }

    get hasNoReport() {
        return !this.reportId;
    }

    // ── Headline + bulk state ────────────────────────────────────

    get headlineDisplay() {
        const n = this.itemsRaw.length;
        const noun = n === 1 ? "item" : "items";
        return `${n} deployed ${noun}, awaiting your verification`;
    }

    get selectedCount() {
        return this._selectedPresentIds().length;
    }

    get bulkDoneLabel() {
        return `Mark Done (${this.selectedCount})`;
    }

    get isBulkDoneDisabled() {
        return this.isSaving || this.selectedCount === 0;
    }

    get isAllSelected() {
        return this.itemsRaw.length > 0 && this.selectedCount === this.itemsRaw.length;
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

    handleOpenReport() {
        if (!this.reportId) {
            return;
        }
        this[NavigationMixin.Navigate]({
            type: "standard__recordPage",
            attributes: {
                recordId: this.reportId,
                objectApiName: "Report",
                actionName: "view"
            }
        });
    }

    // ── Selection ────────────────────────────────────────────────

    handleRowSelect(event) {
        const workItemId = event.target.dataset.workItemId;
        if (!workItemId) {
            return;
        }
        const next = this.selectedIds.filter((id) => id !== workItemId);
        if (event.target.checked) {
            next.push(workItemId);
        }
        this.selectedIds = next;
    }

    handleSelectAll(event) {
        this.selectedIds = event.target.checked
            ? this.itemsRaw.map((dto) => dto.workItemId)
            : [];
    }

    // ── Mark Done ────────────────────────────────────────────────

    handleBulkDone() {
        this._markDoneIds(this._selectedPresentIds());
    }

    handleRowDone(event) {
        const workItemId = event.currentTarget.dataset.workItemId;
        if (!workItemId) {
            return;
        }
        this._markDoneIds([workItemId]);
    }

    // ── Send it back ─────────────────────────────────────────────

    handleOpenSendBack(event) {
        this.handleCancelSendBack();
        this.sendingBackId = event.currentTarget.dataset.workItemId;
    }

    handleCancelSendBack() {
        this.sendingBackId = null;
        this.sendBackReason = "";
        this.sendBackError = "";
    }

    handleReason(event) {
        this.sendBackReason = event.detail.value;
        this.sendBackError = "";
    }

    handleSendBack(event) {
        const workItemId = event.currentTarget.dataset.workItemId;
        const reason = (this.sendBackReason || "").trim();
        if (!reason) {
            this.sendBackError = "Say what isn't right, so it can be fixed. Nothing was changed.";
            return;
        }
        if (reason.length > REASON_MAX) {
            this.sendBackError = `The reason can hold ${REASON_MAX} characters. This is ${reason.length - REASON_MAX} too many. Nothing was changed.`;
            return;
        }
        const row = this.itemsRaw.find((dto) => dto.workItemId === workItemId);
        this.isSaving = true;
        sendBackApex({ workItemId, reason })
            .then((stage) => {
                this.handleCancelSendBack();
                this._toast("Sent back", `${(row && (row.briefDescription || row.name)) || "The item"}: moved to ${stage}, with your reason on it.`, "success");
                window.dispatchEvent(new CustomEvent("deliveryhubdecided"));
            })
            .catch((err) => {
                // Also as a message: when the item has moved on, the refresh takes its row away.
                this.sendBackError = this._errorText(err, "It could not be sent back. Nothing was changed.");
                this._toast("Not sent back", this.sendBackError, "error");
            })
            .finally(() => {
                this.isSaving = false;
                return refreshApex(this.wiredResult);
            });
    }

    handleRefresh() {
        if (this.wiredResult) {
            refreshApex(this.wiredResult);
        }
    }

    _markDoneIds(ids) {
        if (ids.length === 0 || this.isSaving) {
            return;
        }
        this.isSaving = true;
        markDoneApex({ workItemIds: ids })
            .then((result) => {
                this.isSaving = false;
                this.selectedIds = [];
                this._toastBulkOutcome(result, "closed out", "Marked done");
                return refreshApex(this.wiredResult);
            })
            .catch((err) => {
                this.isSaving = false;
                this._toast(
                    "Mark done failed",
                    this._errorText(err, "The selected items could not be closed out."),
                    "error"
                );
            });
    }

    // ── Internals ────────────────────────────────────────────────

    _selectedPresentIds() {
        const present = new Set(this.itemsRaw.map((dto) => dto.workItemId));
        return this.selectedIds.filter((id) => present.has(id));
    }

    _toastBulkOutcome(result, verb, successTitle) {
        const succeeded = result && result.succeededCount ? result.succeededCount : 0;
        const failed = result && result.failedCount ? result.failedCount : 0;
        if (failed === 0) {
            const noun = succeeded === 1 ? "item" : "items";
            this._toast(successTitle, `${succeeded} ${noun} ${verb}.`, "success");
        } else if (succeeded === 0) {
            this._toast(`${successTitle} failed`, `0 ${verb}, ${failed} failed.`, "error");
        } else {
            this._toast("Partially complete", `${succeeded} ${verb}, ${failed} failed.`, "warning");
        }
    }

    _toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    _errorText(err, fallback) {
        if (err && err.body && err.body.message) {
            return err.body.message;
        }
        return fallback;
    }

    _ageDisplay(stageEnteredAt) {
        if (!stageEnteredAt) {
            return "waiting";
        }
        const entered = new Date(stageEnteredAt).getTime();
        if (!Number.isFinite(entered)) {
            return "waiting";
        }
        const days = Math.max(0, Math.floor((Date.now() - entered) / MS_PER_DAY));
        if (days === 0) {
            return "waiting since today";
        }
        if (days === 1) {
            return "waiting 1 day";
        }
        return `waiting ${days} days`;
    }
}
