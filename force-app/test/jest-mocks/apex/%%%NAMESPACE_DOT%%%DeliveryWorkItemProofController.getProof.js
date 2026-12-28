/**
 * Wire adapter mock for DeliveryWorkItemProofController.getProof.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getProof = createApexTestWireAdapter(jest.fn());
module.exports = { default: getProof };
