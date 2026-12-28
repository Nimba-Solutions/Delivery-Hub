/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Reads hours a person typed. Hours boxes are plain text on
 *               purpose: a number box quietly turns "1,5" into 15.
 * @author       Cloud Nimbus LLC
 */
const HOURS = /^(\d{1,4}(\.(0|00|25|5|50|75))?|\.(25|5|50|75))$/;

export const HOURS_HELP = "Enter hours in quarter steps with a point, like 1.5 or 2.25, up to 9999.";

/** The number typed, or null when it is blank, zero or anything that would have to be guessed at. */
export function readHours(typed) {
    const text = String(typed ?? "").trim();
    return HOURS.test(text) && Number(text) > 0 ? Number(text) : null;
}

export const hoursText = (n) => `${n} ${Number(n) === 1 ? "hour" : "hours"}`;

/** Hours used beyond the approved ones; 0 when within them. Worked out each time, so nobody can clear it by hand. */
export function overBy(approved, used) {
    const over = Math.round(((Number(used) || 0) - (Number(approved) || 0)) * 100) / 100;
    return over > 0 ? over : 0;
}

export const isBlank = (typed) => String(typed ?? "").trim() === "";
