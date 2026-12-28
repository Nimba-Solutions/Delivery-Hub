/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryRecordPayment: amounts it would have
 *               to guess at, one key per form, and refusals that keep the form.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryRecordPayment from "c/deliveryRecordPayment";
import recordPayment from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryPaymentController.recordPayment";

// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
function mount() {
    const el = createElement("c-delivery-record-payment", { is: DeliveryRecordPayment });
    Object.assign(el, { documentId: "d1", name: "DOC-1", owed: 1000 });
    document.body.appendChild(el);
    return el;
}
const field = (el, name) => el.shadowRoot.querySelector(`[data-field="${name}"]`);
const press = async (el, label) => { [...el.shadowRoot.querySelectorAll("lightning-button")].find((b) => b.label === label).click(); await flush(); };
const text = (el) => el.shadowRoot.textContent;

describe("c-delivery-record-payment", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.resetAllMocks();
    });

    it("records what was typed, once per form", async () => {
        recordPayment.mockResolvedValue({ owed: 600 });
        const el = mount();
        const recorded = jest.fn();
        el.addEventListener("recorded", recorded);
        expect(text(el)).toContain("$1,000.00 is still owed on it.");
        field(el, "amount").value = " $1,400.50 ";
        field(el, "day").value = "2026-12-27";
        field(el, "note").value = " Check 12 ";
        await press(el, "Record payment");
        await press(el, "Record payment");
        const [first, second] = recordPayment.mock.calls.map((c) => c[0]);
        expect(first).toMatchObject({ documentId: "d1", amount: 1400.5, paymentDate: "2026-12-27", note: "Check 12" });
        expect(second.requestKey).toBe(first.requestKey);
        expect(recorded.mock.calls[0][0].detail).toEqual({ owed: 600 });
    });

    it.each(["", "abc", "1,5", "1.400,50", "-5", "4 00", "1.234", "14,00"])("refuses %p instead of guessing", async (typed) => {
        const el = mount();
        field(el, "amount").value = typed;
        field(el, "day").value = "2026-12-27";
        await press(el, "Record payment");
        expect(recordPayment).not.toHaveBeenCalled();
        expect(text(el)).toContain("Nothing was recorded.");
    });

    it("needs a day, shows the server's refusal and can be cancelled", async () => {
        const el = mount();
        const cancel = jest.fn();
        el.addEventListener("cancel", cancel);
        field(el, "amount").value = "2000";
        field(el, "day").value = "";
        await press(el, "Record payment");
        expect(text(el)).toContain("the day the money arrived");
        recordPayment.mockRejectedValueOnce({ body: { message: "DOC-1 still owes $1,000.00." } });
        field(el, "day").value = "2026-12-27";
        await press(el, "Record payment");
        expect(text(el)).toContain("DOC-1 still owes $1,000.00.");
        recordPayment.mockRejectedValueOnce(new Error("offline"));
        await press(el, "Record payment");
        expect(text(el)).toContain("It may not have been recorded.");
        await press(el, "Cancel");
        expect(cancel).toHaveBeenCalled();
    });
});
