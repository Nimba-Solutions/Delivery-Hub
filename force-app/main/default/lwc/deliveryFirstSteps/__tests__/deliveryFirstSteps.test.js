/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryFirstSteps: one open step at a time,
 *               no guessing at money, and gone when finished or not allowed.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryFirstSteps from "c/deliveryFirstSteps";
import getSteps from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.getSteps";
import setUp from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.setUp";
import saveCompany from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveCompany";
import saveClient from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveClient";
import saveApprover from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveApprover";
import saveItem from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryFirstStepsController.saveItem";

const BLANK = { show: true, isSetUp: true, approvers: [] };
const EMPTY = { show: true, isSetUp: true, companyName: "Acme Web Studio", approvers: [{ label: "Sam Baker", value: "u1" }] };
const CLIENT = { ...EMPTY, clientId: "c1", clientName: "Acme Bakery", rate: 100 };
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(...answers) {
    answers.forEach((a) => getSteps.mockResolvedValueOnce(a));
    const el = createElement("c-delivery-first-steps", { is: DeliveryFirstSteps });
    document.body.appendChild(el);
    await flush();
    return el;
}
const text = (el) => el.shadowRoot.textContent;
const field = (el, name) => el.shadowRoot.querySelector(`[data-field="${name}"]`);
const press = async (el) => {
    el.shadowRoot.querySelector("lightning-button").click();
    await flush();
};

describe("c-delivery-first-steps", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.resetAllMocks();
    });

    it("sets up a fresh org first", async () => {
        setUp.mockResolvedValue();
        const el = await mount({ show: true, isSetUp: false, approvers: [] }, BLANK);
        expect(text(el)).toContain("Set up this org");
        expect(field(el, "company")).toBeNull();
        await press(el);
        expect(setUp).toHaveBeenCalledTimes(1);
        expect(text(el)).toContain("Done: this org is set up");
        expect(field(el, "company")).not.toBeNull();
    });

    it("starts with your own company", async () => {
        saveCompany.mockResolvedValue();
        const el = await mount(BLANK, EMPTY);
        await press(el);
        expect(saveCompany).not.toHaveBeenCalled();
        field(el, "company").value = "Acme Web Studio";
        await press(el);
        expect(saveCompany).toHaveBeenCalledWith({ companyName: "Acme Web Studio" });
        expect(text(el)).toContain("Done: Acme Web Studio sends the invoices");
    });

    it("saves the client and moves to the next step", async () => {
        saveClient.mockResolvedValue();
        const el = await mount(EMPTY, CLIENT);
        expect(text(el)).toContain("2 of 6 done");
        field(el, "name").value = " Acme Bakery ";
        field(el, "rate").value = "87,50";
        await press(el);
        expect(saveClient).not.toHaveBeenCalled();
        expect(text(el)).toContain("Nothing was saved.");
        field(el, "rate").value = "$87.50";
        await press(el);
        expect(saveClient).toHaveBeenCalledWith({ clientId: null, clientName: "Acme Bakery", email: "", rate: 87.5 });
        expect(text(el)).toContain("3 of 6 done");
        expect(text(el)).toContain("Done: Acme Bakery, $100.00 an hour");
    });

    it("asks for a person before saving the approver", async () => {
        saveApprover.mockResolvedValue();
        const el = await mount(CLIENT, { ...CLIENT, approverName: "Sam Baker" });
        await press(el);
        expect(saveApprover).not.toHaveBeenCalled();
        el.shadowRoot.querySelector("lightning-combobox").dispatchEvent(new CustomEvent("change", { detail: { value: "u1" } }));
        await press(el);
        expect(saveApprover).toHaveBeenCalledWith({ userId: "u1" });
        expect(text(el)).toContain("Sam Baker approves the hours");
    });

    it("adds the work, then offers to open it", async () => {
        saveItem.mockResolvedValue("w1");
        const ready = { ...CLIENT, approverName: "Sam Baker" };
        const el = await mount(ready, { ...ready, itemId: "w1", itemTitle: "Order form" });
        field(el, "title").value = "Order form";
        await press(el);
        expect(saveItem).toHaveBeenCalledWith({ title: "Order form", details: "", clientId: "c1" });
        expect(text(el)).toContain("5 of 6 done");
        expect(el.shadowRoot.querySelector("lightning-button").label).toBe("Open the work");
    });

    it("keeps what was typed when the server refuses, and says why", async () => {
        saveClient.mockRejectedValue({ body: { message: "The name can hold 80 characters." } });
        const el = await mount(EMPTY);
        field(el, "name").value = "Acme";
        field(el, "rate").value = "100";
        await press(el);
        expect(text(el)).toContain("The name can hold 80 characters.");
        expect(field(el, "name").value).toBe("Acme");
    });

    it("ticks steps that were done some other way", async () => {
        const el = await mount({ ...BLANK, clientId: "c1", clientName: "Acme Bakery", rate: 100, approverName: "Sam Baker", itemId: "w1", itemTitle: "Order form", isSent: true });
        expect(text(el)).toContain("5 of 6 done");
        expect(text(el)).toContain("Done: an offer was sent for approval");
        expect(field(el, "company")).not.toBeNull();
    });

    it("is not there when finished or not allowed", async () => {
        expect(text(await mount({ show: false, approvers: [] }))).toBe("");
        getSteps.mockRejectedValueOnce(new Error("no access"));
        expect(text(await mount())).toBe("");
    });
});
