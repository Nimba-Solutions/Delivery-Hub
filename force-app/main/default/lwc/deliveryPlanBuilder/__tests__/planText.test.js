import { readSteps } from "../planText";

describe("readSteps", () => {
    it("reads hours and waits in either order", () => {
        expect(readSteps("Design the page, 6h\nBuild it (12.5 hours) after 1\nTest, after 1 and 2, 3 hrs")).toEqual([
            { title: "Design the page", hours: 6, waitsOn: [] },
            { title: "Build it", hours: 12.5, waitsOn: [1] },
            { title: "Test", hours: 3, waitsOn: [1, 2] }
        ]);
    });

    it("drops bullets, boxes and numbers, and skips blank lines", () => {
        expect(readSteps("- One\n\n* Two\n[ ] Three\n4) Four").map((s) => s.title)).toEqual(["One", "Two", "Three", "Four"]);
    });

    it("follows the numbers written in the list", () => {
        expect(readSteps("2. Design\n4. Build after 2\n7. Test after 4")[2].waitsOn).toEqual([2]);
    });

    it("leaves ordinary words and numbers alone", () => {
        expect(readSteps("Call after lunch\nAdd 3 photos\n24h support page")).toEqual([
            { title: "Call after lunch", hours: null, waitsOn: [] },
            { title: "Add 3 photos", hours: null, waitsOn: [] },
            { title: "24h support page", hours: null, waitsOn: [] }
        ]);
    });

    it("keeps an unknown number so the server can refuse it", () => {
        expect(readSteps("Design\nBuild after 9")[1].waitsOn).toEqual([9]);
    });
});
