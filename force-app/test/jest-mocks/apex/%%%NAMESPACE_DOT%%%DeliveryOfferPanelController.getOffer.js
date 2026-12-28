/**
 * Wire adapter mock for DeliveryOfferPanelController.getOffer.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getOffer = createApexTestWireAdapter(jest.fn());
module.exports = { default: getOffer };
