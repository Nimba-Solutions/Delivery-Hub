/**
 * Wire adapter mock for DeliveryInvoiceAttemptController.getProblems.
 * Used by the automatic invoice jest tests.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getProblems = createApexTestWireAdapter(jest.fn());
module.exports = { default: getProblems };
