/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryOfferPanel: each state in words, the
 *               form only for people who may send, refusing an incomplete
 *               offer before calling the server, and server refusals shown.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryOfferPanel from "c/deliveryOfferPanel";
import getOffer from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.getOffer";
import askForMore from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.askForMore";
import sendProject from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.sendProject";
import sendOffer from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOfferPanelController.sendOffer";

const BASE = { state: "not_sent", canSend: true, itemLabel: "Order form", estimatedHours: 6, approverId: "005A", approvers: [{ label: "Client Approver", value: "005A" }] };
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(data) {
    const el = createElement("c-delivery-offer-panel", { is: DeliveryOfferPanel });
    el.recordId = "a01";
    document.body.appendChild(el);
    getOffer.emit({ ...BASE, ...data });
    await flush();
    return el;
}
const status = (el) => el.shadowRoot.querySelector(".offer-status").textContent;
const send = (el) => el.shadowRoot.querySelector("lightning-button");
const error = (el) => el.shadowRoot.querySelector(".offer-error");

describe("c-delivery-offer-panel", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it("says where the item stands", async () => {
        expect(status(await mount())).toBe("Not sent for approval yet.");
        expect(status(await mount({ state: "waiting", waitingFor: "Client Approver", waitingSince: "2026-12-27T12:00:00Z", waitingHours: 6 }))).toContain("Waiting for Client Approver since");
        expect(status(await mount({ state: "approved", approvedHours: 1, loggedHours: 0 }))).toBe("Approved for 1 hour. 0 hours used.");
        expect(status(await mount({ state: "declined", declineReason: "Too many" }))).toBe("Declined: Too many");
    });

    it("does not call \"not now\" a decline", async () => {
        expect(status(await mount({ state: "declined", deferred: true, declineReason: "Moved to Backlog (not now)" }))).toBe("Not now. Moved to Backlog (not now)");
    });

    it("offers the form only when there is something to send and the user may", async () => {
        expect(send(await mount())).not.toBeNull();
        expect(send(await mount({ canSend: false }))).toBeNull();
        expect(send(await mount({ state: "waiting" }))).toBeNull();
        expect(send(await mount({ state: "declined" })).label).toBe("Send again for approval");
    });

    it("sends hours and approver in one click", async () => {
        sendOffer.mockResolvedValue(false);
        const el = await mount();
        const toast = jest.fn();
        el.addEventListener("lightning__showtoast", toast);
        send(el).click();
        await flush();
        expect(sendOffer).toHaveBeenCalledWith({ workItemId: "a01", hours: 6, approverId: "005A" });
        expect(toast.mock.calls[0][0].detail.title).toBe("Sent");
        // Salesforce drops a message identical to one still on screen, so each names its item.
        expect(toast.mock.calls[0][0].detail.message).toContain("Order form");
    });

    it("refuses an incomplete offer before calling the server", async () => {
        const noHours = await mount({ estimatedHours: null });
        send(noHours).click();
        await flush();
        expect(error(noHours).textContent).toContain("Enter the hours");
        const noApprover = await mount({ approverId: null });
        send(noApprover).click();
        await flush();
        expect(error(noApprover).textContent).toContain("Choose who approves");
        expect(sendOffer).not.toHaveBeenCalled();
    });

    it("refuses hours it would have to guess at", async () => {
        const el = await mount();
        const input = el.shadowRoot.querySelector("lightning-input");
        for (const typed of ["1,5", "-5", "0", "2.3", "abc", "1e3", "99999"]) {
            input.dispatchEvent(new CustomEvent("change", { detail: { value: typed } }));
            send(el).click();
            // eslint-disable-next-line no-await-in-loop
            await flush();
            expect(error(el).textContent).toContain("like 1.5 or 2.25");
        }
        expect(sendOffer).not.toHaveBeenCalled();
        sendOffer.mockResolvedValue(false);
        input.dispatchEvent(new CustomEvent("change", { detail: { value: " 2.25 " } }));
        send(el).click();
        await flush();
        expect(sendOffer.mock.calls[0][0].hours).toBe(2.25);
    });

    it("asks for more hours with a reason, once there are approved hours", async () => {
        askForMore.mockResolvedValue(null);
        const el = await mount({ state: "approved", approvedHours: 10, loggedHours: 8 });
        const click = async (label) => {
            [...el.shadowRoot.querySelectorAll("lightning-button")].find((b) => b.label === label).click();
            await flush();
        };
        const type = (field, value) => el.shadowRoot.querySelector(`[data-field="${field}"]`).dispatchEvent(new CustomEvent("change", { detail: { value } }));
        await click("Ask for more hours");
        await click("Ask for more hours");
        expect(error(el).textContent).toContain("Enter the extra hours");
        type("extra", "4");
        await click("Ask for more hours");
        expect(error(el).textContent).toContain("Say why");
        type("reason", "x".repeat(256));
        await click("Ask for more hours");
        expect(error(el).textContent).toContain("1 too many");
        expect(askForMore).not.toHaveBeenCalled();
        type("reason", " Print version too ");
        await click("Ask for more hours");
        expect(askForMore).toHaveBeenCalledWith({ workItemId: "a01", extraHours: 4, reason: "Print version too" });
    });

    it("offers no second ask while one waits, and none to the client", async () => {
        const waiting = await mount({ state: "waiting", waitingIsExtra: true, approvedHours: 10, loggedHours: 8, waitingHours: 4, waitingFor: "Client Approver", waitingSince: "2026-12-27T12:00:00Z" });
        expect(send(waiting)).toBeNull();
        expect(status(waiting)).toContain("Approved for 10 hours, 8 hours used. Waiting for Client Approver");
        expect(status(waiting)).toContain("4 hours extra");
        expect(send(await mount({ state: "approved", approvedHours: 10, canSend: false }))).toBeNull();
    });

    it("keeps an overrun marked until enough hours are approved", async () => {
        const over = async (data) => (await mount(data)).shadowRoot.querySelector(".offer-over");
        expect((await over({ state: "approved", approvedHours: 10, loggedHours: 12.5 })).textContent).toContain("Over by 2.5 hours.");
        expect((await over({ state: "waiting", waitingIsExtra: true, approvedHours: 10, loggedHours: 12.5, waitingHours: 4, waitingSince: "2026-12-27T12:00:00Z" })).textContent).toContain("Over by 2.5");
        expect(await over({ state: "approved", approvedHours: 12.5, loggedHours: 12.5 })).toBeNull();
        expect(await over({ state: "not_sent", loggedHours: 3 })).toBeNull();
    });

    it("lists only the people the server says can approve", async () => {
        const el = await mount();
        expect(el.shadowRoot.querySelector("lightning-combobox").options).toEqual(BASE.approvers);
    });

    it("does not stay on Loading when the item can't be shown", async () => {
        const el = await mount();
        getOffer.emit(null);
        await flush();
        expect(status(el)).toBe("This could not be loaded. Refresh the page.");
    });

    it("shows why the server refused", async () => {
        sendOffer.mockRejectedValue({ body: { message: "This is already waiting for an answer. Nothing was sent." } });
        const el = await mount();
        send(el).click();
        await flush();
        expect(error(el).textContent).toContain("already waiting");
        getOffer.emit({ ...BASE, state: "waiting", waitingFor: "Client Approver", waitingSince: "2026-12-27T12:00:00Z", waitingHours: 4 });
        await flush();
        expect(send(el)).toBeNull();
        expect(error(el).textContent).toContain("already waiting");
    });

    it("offers the steps of a project, not the project itself", async () => {
        const project = { steps: 7, ready: 5, readyHours: 48, waiting: 1, approved: 0, approvedHours: 0, declined: 0, withoutHours: ["Test a whole order"] };
        sendProject.mockResolvedValue(4);
        const el = await mount({ project });
        const toasts = [];
        el.addEventListener("lightning__showtoast", (e) => toasts.push(e.detail.message));
        expect(status(el)).toBe("7 open steps: 1 waiting for an answer, 5 ready to send (48 hours), 1 without hours.");
        expect(el.shadowRoot.textContent).toContain("Add hours before these can be sent: Test a whole order.");
        expect(el.shadowRoot.querySelector('[data-field="hours"]')).toBeNull();
        expect(send(el).label).toBe("Send 5 steps for approval");
        send(el).click();
        await flush();
        expect(sendProject).toHaveBeenCalledWith({ projectId: "a01", approverId: "005A", expected: 5 });
        expect(toasts).toEqual(["4 waiting for an answer, 1 approved by the standing allowance."]);
    });

    it("shows a client the project without a button", async () => {
        const el = await mount({ canSend: false, approvers: [], project: { steps: 1, ready: 1, readyHours: 1, waiting: 0, approved: 0, approvedHours: 0, declined: 0, withoutHours: [] } });
        expect(status(el)).toContain("1 open step: 1 ready to send");
        expect(send(el)).toBeNull();
    });
});
