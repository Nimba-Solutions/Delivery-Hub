/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  The Board reads dates when it opens and writes them only after a yes.
 * @author       Cloud Nimbus LLC
 */
import fs from 'fs';
import path from 'path';

// The Board can't be rendered in Jest (its template holds a raw namespace token
// in a component attribute), so this guards the one rule in its source.
const source = fs.readFileSync(path.resolve(__dirname, '../deliveryHubBoard.js'), 'utf8');
const bodyOf = (name) => source.slice(source.search(new RegExp(`\\n    (async )?${name}\\(`))).split('\n    }')[0];

describe('c-delivery-hub-board dates', () => {
    it('loads dates without the calculation that writes them', () => {
        expect(bodyOf('loadETAs')).toContain('getStoredETAs()');
        expect(bodyOf('loadETAs')).not.toContain('getWorkItemETAsWithPriority');
    });

    it('calculates in one place, behind a confirmation', () => {
        expect(source.match(/getWorkItemETAsWithPriority\(/g)).toHaveLength(1);
        const body = bodyOf('handleRecalculate');
        expect(body.indexOf('if (!isSure) return')).toBeGreaterThan(-1);
        expect(body.indexOf('if (!isSure) return')).toBeLessThan(body.indexOf('getWorkItemETAsWithPriority('));
    });
});
