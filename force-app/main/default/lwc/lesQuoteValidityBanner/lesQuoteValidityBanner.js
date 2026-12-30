// DIR-2233: re-shipped with the Quote validity release so every org gets the full set (PR #1092 never deployed).
import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import VALID_TO from '@salesforce/schema/Quote.LES_Valid_To__c';
import VALIDITY_STATUS from '@salesforce/schema/Quote.LES_Validity_Status__c';
import NEAR_EXPIRY from '@salesforce/schema/Quote.LES_Validity_Near_Expiry__c';
import NEAR_EXPIRY_LABEL from '@salesforce/label/c.LES_Validity_Near_Expiry_Banner';
import EXPIRED_LABEL from '@salesforce/label/c.LES_Validity_Expired_Banner';

export default class LesQuoteValidityBanner extends LightningElement {
    @api recordId;
    record;

    @wire(getRecord, { recordId: '$recordId', fields: [VALID_TO, VALIDITY_STATUS, NEAR_EXPIRY] })
    wiredRecord({ data }) {
        this.record = data;
    }

    get isExpired() {
        return !!this.record && getFieldValue(this.record, VALIDITY_STATUS) === 'Expired';
    }

    get isNearExpiry() {
        return !!this.record && !this.isExpired && getFieldValue(this.record, NEAR_EXPIRY) === true;
    }

    get nearExpiryMessage() {
        return NEAR_EXPIRY_LABEL.replace('{0}', this.formattedValidTo);
    }

    get expiredMessage() {
        return EXPIRED_LABEL;
    }

    get formattedValidTo() {
        const raw = this.record ? getFieldValue(this.record, VALID_TO) : null;
        if (!raw) {
            return '';
        }
        const [y, m, d] = raw.split('-').map(Number);
        return new Date(y, m - 1, d).toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' });
    }
}