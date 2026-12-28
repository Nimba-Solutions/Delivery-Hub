/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryMonthEnd: yes and no with reasons,
 *               items with no client, an empty month and a failed check.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import Subject from "c/deliveryMonthEnd";
import getMonth from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceCheckController.getMonth";

// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
const text = (el) => el.shadowRoot.textContent;

const MONTH = {
    matching: 1, notMatching: 1, noClientHours: 4,
    clients: [
        { clientId: "a", clientName: "Acme Bakery", isMatch: false, approvedHours: 20, invoicedHours: 18, invoices: ["DOC-1 (Draft)"], notes: [],
            reasons: [{ workItemId: "w1", itemLabel: "Order form", hours: 2, firstDay: "2026-11-28", lastDay: "2026-11-28", reason: "Added or approved after the invoice was made" },
                { workItemId: "w1", itemLabel: "Order form", hours: 3, invoicedHours: 5, reason: "Changed after the invoice was made" }] },
        { clientId: "b", clientName: "Acme Florist", isMatch: true, approvedHours: 12, invoicedHours: 12, invoices: ["DOC-2 (Sent)"], reasons: [],
            notes: [{ workItemId: "w2", itemLabel: "Sign", hours: 1, reason: "Written off" }] }
    ],
    noClient: [{ workItemId: "w9", itemLabel: "Gift cards", hours: 4 }]
};
async function mount() {
    const el = createElement("c-delivery-month-end", { is: Subject });
    document.body.appendChild(el);
    await flush();
    return el;
}

describe("c-delivery-month-end", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.resetAllMocks();
    });

    it("answers yes or no for each client, and says why", async () => {
        getMonth.mockResolvedValue(MONTH);
        const el = await mount();
        expect(text(el)).toContain("1 client matches, 1 does not.");
        expect(text(el)).toContain("Acme Bakery: No");
        expect(text(el)).toContain("20 hours approved, 18 on DOC-1 (Draft).");
        expect(text(el)).toContain("Order form: 2 hours, 28 Nov 2026. Added or approved after the invoice was made.");
        expect(text(el)).toContain("the invoice has 5 hours");
        expect(text(el)).toContain("Acme Florist: Yes");
        expect(text(el)).toContain("Also: Sign: 1 hour. Written off.");
        expect(text(el)).toContain("4 hours that no invoice can pick up.");
    });

    it("checks the month that is picked", async () => {
        getMonth.mockResolvedValue({ clients: [], noClient: [], matching: 0, notMatching: 0, noClientHours: 0 });
        const el = await mount();
        el.shadowRoot.querySelector("lightning-combobox").dispatchEvent(new CustomEvent("change", { detail: { value: "2026-10-01" } }));
        await flush();
        expect(getMonth).toHaveBeenLastCalledWith({ month: "2026-10-01" });
        expect(text(el)).toContain("No hours and no invoices in this month.");
    });

    it("never shows a yes when the check failed", async () => {
        getMonth.mockRejectedValue({ body: { message: "Too much to read." } });
        const el = await mount();
        expect(text(el)).toContain("Too much to read.");
        expect(text(el)).not.toContain("Yes");
    });
});
