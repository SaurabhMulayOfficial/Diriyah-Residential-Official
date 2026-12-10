import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { CloseActionScreenEvent } from 'lightning/actions';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import getQuoteRecordTypeId from '@salesforce/apex/LES_QuoteCreateController.getQuoteRecordTypeId';
import RFP_REQUIRED_MESSAGE from '@salesforce/label/c.LES_RFP_Number_Required_For_Quote';
import OPPORTUNITY_RECORD_TYPE_NAME from '@salesforce/schema/Opportunity.RecordType.DeveloperName';
import OPPORTUNITY_RFP_NUMBER from '@salesforce/schema/Opportunity.LES_RFP_Number__c';

const RECORD_TYPE_CONFIG = {
    LES_Government_Commercial_Leasing: {
        title: 'New Quote - Government Commercial Leasing',
        showRfpNumber: true
    },
    LES_Non_Government_Commercial_Leasing: {
        title: 'New Quote - Non-Government Commercial Leasing',
        showRfpNumber: false
    }
};

const ERROR_UNSUPPORTED_RECORD_TYPE =
    'Quotes can only be created from Government or Non-Government Commercial Leasing opportunities.';
const ERROR_QUOTE_RECORD_TYPE_UNAVAILABLE =
    'The matching Quote record type is not available to your user. Ask your administrator to assign it to your profile or permission set.';
const ERROR_FIELDS_REQUIRED = 'Complete the required fields.';

export default class LesQuoteCreate extends NavigationMixin(LightningElement) {
    /** Opportunity Id, provided by the record action context. */
    @api recordId;

    isSaving = false;
    errorMessage = '';

    recordTypeDeveloperName;
    rfpNumber;
    isOpportunityLoaded = false;

    @wire(getRecord, { recordId: '$recordId', fields: [OPPORTUNITY_RECORD_TYPE_NAME, OPPORTUNITY_RFP_NUMBER] })
    wiredOpportunity({ data, error }) {
        if (data) {
            this.recordTypeDeveloperName = getFieldValue(data, OPPORTUNITY_RECORD_TYPE_NAME);
            this.rfpNumber = getFieldValue(data, OPPORTUNITY_RFP_NUMBER);
            this.isOpportunityLoaded = true;
        } else if (error) {
            this.errorMessage = 'Unable to read the opportunity. Please refresh and try again.';
        }
    }

    /** Quote record type (available to the user) matching the Opportunity record type. */
    @wire(getQuoteRecordTypeId, { developerName: '$supportedDeveloperName' })
    wiredQuoteRecordType({ data, error }) {
        this.quoteRecordTypeId = data;
        this.isQuoteRecordTypeLoaded = data !== undefined || !!error;
    }

    quoteRecordTypeId;
    isQuoteRecordTypeLoaded = false;

    // ---------- Derived state ----------

    get config() {
        return RECORD_TYPE_CONFIG[this.recordTypeDeveloperName];
    }

    /** Only supported record types are looked up; unsupported ones skip the Apex call. */
    get supportedDeveloperName() {
        return this.config ? this.recordTypeDeveloperName : undefined;
    }

    get isDataLoaded() {
        return this.isOpportunityLoaded && (!this.config || this.isQuoteRecordTypeLoaded);
    }

    get isLoading() {
        return !this.errorMessage && !this.isDataLoaded;
    }

    get isRfpMissing() {
        return this.showRfpNumber && !this.rfpNumber;
    }

    get showForm() {
        return this.isDataLoaded && !!this.quoteRecordTypeId && !this.isRfpMissing;
    }

    get showUnsupportedMessage() {
        return this.isDataLoaded && !this.showForm;
    }

    get unsupportedMessage() {
        if (this.config && this.quoteRecordTypeId && this.isRfpMissing) {
            return RFP_REQUIRED_MESSAGE;
        }
        return this.config ? ERROR_QUOTE_RECORD_TYPE_UNAVAILABLE : ERROR_UNSUPPORTED_RECORD_TYPE;
    }

    get title() {
        return this.config?.title ?? 'New Quote';
    }

    get showRfpNumber() {
        return this.config?.showRfpNumber === true;
    }

    // ---------- Handlers ----------

    handleSave() {
        this.errorMessage = '';
        const inputs = [...this.template.querySelectorAll('lightning-input-field')];

        if (!inputs.reduce((valid, input) => input.reportValidity() && valid, true)) {
            this.errorMessage = ERROR_FIELDS_REQUIRED;
            return;
        }

        const fields = Object.fromEntries(inputs.map((input) => [input.fieldName, input.value]));
        this.isSaving = true;
        this.template
            .querySelector('lightning-record-edit-form')
            .submit({ ...fields, OpportunityId: this.recordId });
    }

    handleSuccess(event) {
        this.isSaving = false;
        this.dispatchEvent(
            new ShowToastEvent({ title: 'Success', message: 'Quote created.', variant: 'success' })
        );
        this.closeAction();
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: event.detail.id, objectApiName: 'Quote', actionName: 'view' }
        });
    }

    handleError() {
        // lightning-messages displays the server error; just re-enable the form.
        this.isSaving = false;
    }

    closeAction() {
        this.dispatchEvent(new CloseActionScreenEvent());
    }
}