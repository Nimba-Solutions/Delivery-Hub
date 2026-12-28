/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliverySimpleView.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliverySimpleView from "c/deliverySimpleView";
import isOn from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySimpleViewController.isOn";
import setOn from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySimpleViewController.setOn";

// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

describe("c-delivery-simple-view", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it("says which way it is, turns it off, and says when it could not", async () => {
        const el = createElement("c-delivery-simple-view", { is: DeliverySimpleView });
        document.body.appendChild(el);
        isOn.emit(true);
        await flush();
        const button = () => el.shadowRoot.querySelector("lightning-button");
        expect(el.shadowRoot.textContent).toContain("Simple view is on.");
        setOn.mockResolvedValueOnce(false).mockRejectedValueOnce({ body: { message: "Only an admin can." } });
        button().click();
        await flush();
        expect(setOn).toHaveBeenCalledWith({ turnOn: false });
        expect(el.shadowRoot.textContent).toContain("Simple view is off.");
        button().click();
        await flush();
        expect(el.shadowRoot.textContent).toContain("Only an admin can.");
        expect(el.shadowRoot.textContent).toContain("Simple view is off.");
    });
});
