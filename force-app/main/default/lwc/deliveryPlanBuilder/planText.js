/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Reads a typed or pasted list into steps. "Build the page, 12h, after 1"
 *               becomes { title: "Build the page", hours: 12, waitsOn: [1] }.
 * @author       Cloud Nimbus LLC
 */
const LEAD = /^\s*(?:[-*•]\s*)?(?:\[[ xX]?\]\s*)?(?:(\d{1,3})[.)]\s+)?/;
// At the end or between commas, so "24h support page" keeps its name.
const HOURS = /[\s,;:(–-]+(\d+(?:\.\d+)?)\s*(?:h|hrs?|hours?)\)?\s*(?=$|[,;])/i;
const AFTER = /[\s,;:(–-]*\b(?:after|waits on|needs)\s+(?:steps?\s+)?(\d{1,3}(?:\s*(?:,|and|&|\+)\s*\d{1,3})*)\s*\)?\s*$/i;

/**
 * @param {string} text One step on each line.
 * @returns {{title: string, hours: number|null, waitsOn: number[]}[]} Steps in order. waitsOn counts from 1.
 */
export function readSteps(text) {
    const written = [];
    const steps = String(text || "").split(/\r?\n/).filter((line) => line.trim()).map((line, i) => {
        const lead = LEAD.exec(line);
        written.push(lead[1] ? Number(lead[1]) : i + 1);
        let title = line.slice(lead[0].length);
        let hours = null;
        let waitsOn = [];
        // Hours and waits can come in either order, so look for the wait again once the hours are gone.
        const takeWaits = () => {
            const after = AFTER.exec(title);
            if (after) {
                waitsOn = after[1].match(/\d+/g).map(Number);
                title = title.slice(0, after.index);
            }
        };
        takeWaits();
        const h = HOURS.exec(title);
        if (h) {
            hours = Number(h[1]);
            title = title.slice(0, h.index) + title.slice(h.index + h[0].length);
        }
        takeWaits();
        return { title: title.trim().replace(/[\s,;:–-]+$/, ""), hours, waitsOn };
    });
    // The list may carry its own numbers (2, 4, 7): "after 4" means the line numbered 4.
    const unique = new Set(written).size === written.length;
    steps.forEach((s) => {
        s.waitsOn = [...new Set(s.waitsOn.map((n) => (unique && written.includes(n) ? written.indexOf(n) + 1 : n)))];
    });
    return steps;
}
