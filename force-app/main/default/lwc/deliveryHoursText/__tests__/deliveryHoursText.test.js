/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryHoursText: the day in the person's own
 *               time zone, and hours that would have to be guessed at.
 * @author       Cloud Nimbus LLC
 */
import { todayIso, readHours, monthOptions } from "c/deliveryHoursText";

describe("c/deliveryHoursText", () => {
    it("says the day where the person is, not where the laptop is", () => {
        const now = new Date("2027-01-01T06:45:00Z");
        expect(todayIso(now, "America/Los_Angeles")).toBe("2026-12-31");
        expect(todayIso(now, "America/New_York")).toBe("2027-01-01");
        expect(todayIso(now, "Asia/Tokyo")).toBe("2027-01-01");
    });

    it("offers months in order, across a new year", () => {
        const [next, current] = monthOptions(0, 1);
        expect(current.value).toBe(`${todayIso().slice(0, 7)}-01`);
        expect(next.value > current.value).toBe(true);
    });

    it("does not guess at hours", () => {
        expect(["1.5", ".25", "1,5", "0", "-1", "", "1.1"].map(readHours)).toEqual([1.5, 0.25, null, null, null, null, null]);
    });
});
