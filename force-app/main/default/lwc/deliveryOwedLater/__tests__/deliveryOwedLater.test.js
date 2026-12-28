/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryOwedLater: totals and money, putting
 *               hours off, billing them on a chosen month, writing them off
 *               with a reason, and showing the server's refusals.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryOwedLater from "c/deliveryOwedLater";
import getOwedLater from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.getOwedLater";
import getBillable from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.getBillable";
import putOff from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.putOff";
import billNow from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.billNow";
import writeOff from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryOwedLaterController.writeOff";

const OWED = {
    hours: 8.5, amount: 750, hoursNoRate: 1,
    piles: [
        { key: "k1", clientName: "Acme Bakery", waitsFor: "After the shop opens", isDue: false, lines: 2, hours: 5, amount: 500, hoursNoRate: 0, items: ["Order form"], logIds: ["l1", "l2"] },
        { key: "k2", clientName: null, waitsUntil: "2026-12-01", isDue: true, lines: 1, hours: 1, amount: 0, hoursNoRate: 1, items: ["Menu page"], logIds: ["l3"] }
    ]
};
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
async function mount(data = OWED) {
    const el = createElement("c-delivery-owed-later", { is: DeliveryOwedLater });
    document.body.appendChild(el);
    getOwedLater.emit(data);
    await flush();
    return el;
}
const button = (el, label) => [...el.shadowRoot.querySelectorAll("lightning-button")].find((b) => b.label.startsWith(label));
const press = async (el, label) => { button(el, label).click(); await flush(); };
const combo = (el, label) => [...el.shadowRoot.querySelectorAll("lightning-combobox")].find((c) => c.label === label);
const text = (el) => el.shadowRoot.textContent;

describe("c-delivery-owed-later", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.resetAllMocks();
    });

    it("shows the total, each pile and the hours with no rate", async () => {
        const el = await mount();
        expect(text(el)).toContain("8.5 hours, $750, 1 hour of it with no hourly rate. None of it goes on an invoice until you bill it.");
        expect(text(el)).toContain("Acme Bakery: After the shop opens");
        expect(text(el)).toContain("No client: 1 Dec 2026");
        expect(text(el)).toContain("1 line, 1 hour, no hourly rate is set");
        expect(text(el)).toContain("The date has come.");
    });

    it("puts chosen hours off", async () => {
        getBillable.mockResolvedValue([
            { logId: "a", itemLabel: "Order form", workDate: "2026-12-02", hours: 2, description: "x" },
            { logId: "b", itemLabel: "Order form", workDate: "2026-12-03", hours: 1.5 }
        ]);
        putOff.mockResolvedValue({ hours: 2, invoices: ["DOC-1 was made again as DOC-2"] });
        const el = await mount();
        await press(el, "Put hours off");
        expect(text(el)).toContain("Choose a client.");
        combo(el, "Client").dispatchEvent(new CustomEvent("change", { detail: { value: "c1" } }));
        await flush();
        const group = el.shadowRoot.querySelector("lightning-checkbox-group");
        expect(group.options[0].label).toBe("2 Dec 2026, Order form: 2 hours (x)");
        await press(el, "Bill 0 hours later");
        expect(text(el)).toContain("Choose the hours first.");
        group.dispatchEvent(new CustomEvent("change", { detail: { value: ["a"] } }));
        await flush();
        await press(el, "Bill 2 hours later");
        expect(text(el)).toContain("Say what these hours are waiting for");
        expect(putOff).not.toHaveBeenCalled();
        el.shadowRoot.querySelector('[data-field="waitsFor"]').value = " After the shop opens ";
        await press(el, "Bill 2 hours later");
        expect(putOff).toHaveBeenCalledWith({ logIds: ["a"], waitsFor: "After the shop opens", waitsUntil: null });
        expect(text(el)).toContain("2 hours put off. DOC-1 was made again as DOC-2.");
    });

    it("bills a pile on the chosen month", async () => {
        billNow.mockResolvedValue({ hours: 5, invoices: [] });
        const el = await mount();
        await press(el, "Bill it now");
        const months = combo(el, "Which month's invoice?");
        expect(months.options.length).toBe(5);
        months.dispatchEvent(new CustomEvent("change", { detail: { value: months.options[1].value } }));
        await press(el, "Bill 5 hours");
        expect(billNow).toHaveBeenCalledWith({ logIds: ["l1", "l2"], billMonth: months.options[1].value });
        expect(text(el)).toContain(`5 hours will be on the ${months.options[1].label} invoice`);
    });

    it("shows why the server said no, and keeps the form", async () => {
        billNow.mockRejectedValue({ body: { message: "That invoice was already sent." } });
        const el = await mount();
        await press(el, "Bill it now");
        await press(el, "Bill 5 hours");
        expect(text(el)).toContain("That invoice was already sent.");
        expect(combo(el, "Which month's invoice?")).toBeTruthy();
    });

    it("does not drop a date that can't be read", async () => {
        getBillable.mockResolvedValue([{ logId: "a", itemLabel: "Order form", workDate: "2026-12-02", hours: 2 }]);
        const el = await mount();
        await press(el, "Put hours off");
        combo(el, "Client").dispatchEvent(new CustomEvent("change", { detail: { value: "c1" } }));
        await flush();
        el.shadowRoot.querySelector("lightning-checkbox-group").dispatchEvent(new CustomEvent("change", { detail: { value: ["a"] } }));
        await flush();
        el.shadowRoot.querySelector('[data-field="waitsFor"]').value = "After launch";
        el.shadowRoot.querySelector('[data-field="waitsUntil"]').checkValidity = () => false;
        await press(el, "Bill 2 hours later");
        expect(putOff).not.toHaveBeenCalled();
        expect(text(el)).toContain("That date can't be read.");
    });

    it("still says why when the pile is gone after a refusal", async () => {
        const el = await mount();
        writeOff.mockImplementation(() => {
            getOwedLater.emit({ ...OWED, piles: [OWED.piles[1]] });
            return Promise.reject({ body: { message: "Already billed." } }); // eslint-disable-line prefer-promise-reject-errors
        });
        await press(el, "Write off");
        el.shadowRoot.querySelector('[data-field="reason"]').value = "Goodwill";
        await press(el, "Write off 5 hours");
        await flush();
        expect(text(el)).not.toContain("Acme Bakery");
        expect(text(el)).toContain("Already billed.");
    });

    it("writes off only with a reason", async () => {
        writeOff.mockResolvedValue(5);
        const el = await mount();
        await press(el, "Write off");
        await press(el, "Write off 5 hours");
        expect(writeOff).not.toHaveBeenCalled();
        expect(text(el)).toContain("Say why");
        el.shadowRoot.querySelector('[data-field="reason"]').value = "Goodwill";
        await press(el, "Write off 5 hours");
        expect(writeOff).toHaveBeenCalledWith({ logIds: ["l1", "l2"], reason: "Goodwill" });
        expect(text(el)).toContain("5 hours written off.");
    });

    it("says when there is nothing, and when it can't load", async () => {
        const el = await mount({ hours: 0, amount: 0, hoursNoRate: 0, piles: [] });
        expect(text(el)).toContain("Nothing. No hours are waiting");
        getOwedLater.error();
        await flush();
        expect(text(el)).toContain("could not be loaded");
    });
});
