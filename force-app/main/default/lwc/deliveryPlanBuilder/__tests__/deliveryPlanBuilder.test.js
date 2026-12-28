import { createElement } from "lwc";
import DeliveryPlanBuilder from "c/deliveryPlanBuilder";
import preview from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryPlanController.preview";
import createPlan from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryPlanController.createPlan";


const PLAN = {
    startDate: "2027-01-08", endDate: "2027-01-12", totalHours: 7, withoutHours: 1,
    steps: [
        { title: "Design", hours: 7, startDate: "2027-01-08", endDate: "2027-01-11", waitsOn: [] },
        { title: "Build", hours: null, startDate: "2027-01-12", endDate: "2027-01-12", waitsOn: [1] }
    ]
};
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
const field = (el, name) => el.shadowRoot.querySelector(`[data-field="${name}"]`);
const press = (el, name) => el.shadowRoot.querySelector(`[data-action="${name}"]`).click();
const type = (el, name, value) => field(el, name).dispatchEvent(new CustomEvent("change", { detail: { value } }));

async function mount(props = {}) {
    const el = Object.assign(createElement("c-delivery-plan-builder", { is: DeliveryPlanBuilder }), props);
    document.body.appendChild(el);
    await flush();
    return el;
}

describe("c-delivery-plan-builder", () => {
    beforeEach(() => {
        preview.mockResolvedValue(PLAN);
        createPlan.mockResolvedValue("a00");
    });
    afterEach(() => {
        document.body.replaceChildren();
        jest.clearAllMocks();
    });

    it("previews typed steps as bars, and striped where hours are missing", async () => {
        const el = await mount();
        type(el, "text", "Design, 7h\nBuild after 1");
        press(el, "preview");
        await flush();
        expect(preview.mock.calls[0][0].steps[1]).toEqual({ title: "Build", hours: null, waitsOn: [1] });
        const bars = [...el.shadowRoot.querySelectorAll(".plan-bar")];
        expect(bars.map((b) => b.classList.contains("plan-bar_guess"))).toEqual([false, true]);
        expect(bars[0].style.width).toMatch(/^80/);
        expect(el.shadowRoot.querySelector(".plan-summary").textContent).toContain("2 steps, 7 hours");
    });

    it("takes the preview away when something that moves dates changes", async () => {
        const el = await mount();
        press(el, "preview");
        await flush();
        type(el, "projectName", "Shop");
        await flush();
        expect(el.shadowRoot.querySelector(".plan-rows")).not.toBeNull();
        type(el, "hoursPerDay", "4");
        await flush();
        expect(el.shadowRoot.querySelector(".plan-rows")).toBeNull();
    });

    it("needs a name, then creates and tells the page", async () => {
        const el = await mount({ batchKey: "b1" });
        const made = jest.fn();
        el.addEventListener("plancreated", made);
        expect(field(el, "text")).toBeNull();
        press(el, "preview");
        await flush();
        press(el, "create");
        await flush();
        expect(createPlan).not.toHaveBeenCalled();
        type(el, "projectName", "Shop");
        press(el, "create");
        await flush();
        expect(createPlan.mock.calls[0][0]).toMatchObject({ projectName: "Shop", batchKey: "b1", clientId: null });
        expect(made).toHaveBeenCalledTimes(1);
        expect(el.shadowRoot.querySelector(".plan-done").textContent).toContain("on the timeline");
    });

    it("says why the server refused, and catches a comma in hours a day", async () => {
        preview.mockRejectedValue({ body: { message: "Step 2 waits on itself." } });
        const el = await mount();
        press(el, "preview");
        await flush();
        expect(el.shadowRoot.querySelector(".plan-error").textContent).toBe("Step 2 waits on itself.");
        type(el, "hoursPerDay", "7,5");
        press(el, "preview");
        await flush();
        expect(preview).toHaveBeenCalledTimes(1);
        expect(el.shadowRoot.querySelector(".plan-error").textContent).toContain("point");
    });
});
