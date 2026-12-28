/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Plan a project: type or paste the steps, see them on a timeline,
 *               then create the project with its dates and links in one press.
 *               With batch-key set, the steps come from the reader's own drafts.
 *               The server works out the dates, for the preview and for real, so
 *               what is shown is what is saved. Fires "plancreated" with the id.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api, wire } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import getClients from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryPlanController.getClients";
import preview from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryPlanController.preview";
import createPlan from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryPlanController.createPlan";
import { readSteps } from "./planText";

const DAY = 86400000;
const EXAMPLE = "Design the page, 6h\nWrite the words, 4h\nBuild it, 12h, after 1 and 2\nTest it, 3h, after 3";
const day = (iso) => Date.parse(`${iso}T00:00:00Z`) / DAY;
const nice = (iso) => new Date(`${iso}T00:00:00Z`).toLocaleDateString(undefined, { month: "short", day: "numeric", timeZone: "UTC" });
const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;

export default class DeliveryPlanBuilder extends NavigationMixin(LightningElement) {
    /** A batch of the reader's own drafts. Empty: the steps are typed here. */
    @api batchKey;

    projectName = "";
    text = "";
    clientId = "";
    startDate = "";
    hoursPerDay = "6";
    sideBySide = false;
    plan = null;
    errorMessage = "";
    isBusy = false;
    createdId = null;
    doneMessage = "";
    example = EXAMPLE;
    clients = [];
    turn = 0;

    connectedCallback() {
        const now = new Date();
        this.startDate = [now.getFullYear(), String(now.getMonth() + 1).padStart(2, "0"), String(now.getDate()).padStart(2, "0")].join("-");
    }

    @wire(getClients)
    wiredClients({ data }) {
        this.clients = data || [];
    }

    get isTyped() {
        return !this.batchKey;
    }

    get canPlanAnother() {
        return this.isTyped;
    }

    get clientOptions() {
        return [{ label: "No client yet", value: "" }, ...this.clients.map(({ label, value }) => ({ label, value }))];
    }

    get summary() {
        const p = this.plan;
        const missing = p.withoutHours ? ` ${plural(p.withoutHours, "step")} without hours, shown as one striped day.` : "";
        return `${plural(p.steps.length, "step")}, ${plural(p.totalHours, "hour")}, ${nice(p.startDate)} to ${nice(p.endDate)}.${missing}`;
    }

    get createHint() {
        return this.clientId ? "Anyone with the app can see it, your client too. Nothing is sent for approval." : "Anyone with the app can see it. Nothing is sent for approval.";
    }

    get rows() {
        const first = day(this.plan.startDate);
        const span = day(this.plan.endDate) - first + 1;
        return this.plan.steps.map((s, i) => {
            const noHours = s.hours === null || s.hours === undefined;
            const from = ((day(s.startDate) - first) / span) * 100;
            const width = ((day(s.endDate) - day(s.startDate) + 1) / span) * 100;
            const dates = s.startDate === s.endDate ? nice(s.startDate) : `${nice(s.startDate)} to ${nice(s.endDate)}`;
            const waits = s.waitsOn && s.waitsOn.length ? `, after ${s.waitsOn.join(" and ")}` : "";
            return {
                key: String(i),
                number: i + 1,
                title: s.title,
                meta: `${noHours ? "No hours yet" : plural(s.hours, "hour")}, ${dates}${waits}`,
                barClass: noHours ? "plan-bar plan-bar_guess" : "plan-bar",
                barStyle: `left:${from.toFixed(3)}%;width:${width.toFixed(3)}%`
            };
        });
    }

    handleChange(event) {
        const field = event.target.dataset.field;
        this[field] = event.target.type === "checkbox" ? event.target.checked : event.detail.value;
        // An old preview must never be what someone creates from. The name and client don't move dates.
        if (field !== "projectName" && field !== "clientId") {
            this.plan = null;
            this.turn++;
        }
        this.errorMessage = "";
    }

    async handlePreview() {
        const turn = ++this.turn;
        const request = this._request();
        if (!request) {
            return;
        }
        this.isBusy = true;
        try {
            const plan = await preview(request);
            if (turn === this.turn) {
                this.plan = plan;
                this.errorMessage = "";
            }
        } catch (error) {
            this.plan = null;
            this._fail(error);
        } finally {
            this.isBusy = false;
        }
    }

    async handleCreate() {
        if (this.isBusy) {
            return;
        }
        if (!this.projectName.trim()) {
            this.errorMessage = "Give the project a name.";
            return;
        }
        const request = this._request();
        if (!request) {
            return;
        }
        this.isBusy = true;
        try {
            const id = await createPlan({ projectName: this.projectName, clientId: this.clientId || null, ...request });
            this.doneMessage = `"${this.projectName.trim()}" is on the timeline with ${plural(this.plan.steps.length, "step")}.`;
            this.createdId = id;
            this.dispatchEvent(new CustomEvent("plancreated", { detail: id }));
        } catch (error) {
            this._fail(error);
        } finally {
            this.isBusy = false;
        }
    }

    handleOpen() {
        this[NavigationMixin.Navigate]({ type: "standard__recordPage", attributes: { recordId: this.createdId, actionName: "view" } });
    }

    handleReset() {
        this.createdId = null;
        this.plan = null;
        this.projectName = "";
        this.text = "";
    }

    _request() {
        const hours = String(this.hoursPerDay).trim();
        if (!/^\d{1,2}(\.\d{1,2})?$/.test(hours)) {
            this.errorMessage = "Enter hours a day as a number with a point, like 6 or 7.5.";
            return null;
        }
        return {
            steps: this.isTyped ? readSteps(this.text) : [],
            batchKey: this.batchKey || null,
            options: { startDate: this.startDate || null, hoursPerDay: Number(hours), sideBySide: this.sideBySide }
        };
    }

    _fail(error) {
        this.errorMessage = (error && error.body && error.body.message) || "That didn't work. Refresh the page and try again.";
    }
}
