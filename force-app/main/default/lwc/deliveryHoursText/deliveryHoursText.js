/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Reads hours a person typed. Hours boxes are plain text on
 *               purpose: a number box quietly turns "1,5" into 15.
 * @author       Cloud Nimbus LLC
 */
import TIME_ZONE from "@salesforce/i18n/timeZone";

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

export const lineText = (n) => `${n} ${n === 1 ? "line" : "lines"}`;

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** A plain day, like 22 Dec 2026. Not through Date: that would show the 21st west of London. */
export function dayText(iso) {
    if (!iso) {
        return "no day";
    }
    const [year, month, day] = iso.split("-").map(Number);
    return `${day} ${MONTHS[month - 1]} ${year}`;
}

/** Dollars, with cents only when there are some. */
export const moneyText = (n) =>
    new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", minimumFractionDigits: Number(n) % 1 ? 2 : 0 }).format(Number(n) || 0);

const LONG_MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

/** Today as 2026-12-27 in the person's Salesforce time zone, which is the day the server checks against. The laptop's clock can be a day ahead. */
export function todayIso(now = new Date(), timeZone = TIME_ZONE) {
    const part = Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(now).map((p) => [p.type, p.value]));
    return `${part.year}-${part.month}-${part.day}`;
}

/** True when a date was typed that isn't one. The box then reports no value, so without this it would be dropped in silence. */
export const isBadDate = (input) => typeof input.checkValidity === "function" && input.checkValidity() === false;

export const DATE_HELP = "That date can't be read. Pick it from the calendar.";

/** Months around today for a picker, newest first: { label: "December 2026", value: "2026-12-01" }. 0 is this month. */
export function monthOptions(from, to) {
    const [year, month] = todayIso().split("-").map(Number);
    const out = [];
    for (let i = to; i >= from; i--) {
        const d = new Date(year, month - 1 + i, 1);
        out.push({ label: `${LONG_MONTHS[d.getMonth()]} ${d.getFullYear()}`, value: `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-01` });
    }
    return out;
}

/** Dollars, always with cents: for an exact amount someone owes or pays. */
export const dollarsText = (n) => new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }).format(Number(n) || 0);
