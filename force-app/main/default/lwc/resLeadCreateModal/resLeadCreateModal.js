import { LightningElement, track, api, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import { getPicklistValues as getRecordTypePicklistValues } from 'lightning/uiObjectInfoApi';

import getPicklistValues from '@salesforce/apex/RES_LeadCreateController.getPicklistValues';
import isSystemAdmin from '@salesforce/apex/RES_LeadCreateController.isSystemAdmin';
import hasLeadSourceAccessByRole from '@salesforce/apex/RES_LeadCreateController.hasLeadSourceAccessByRole';
import createLead from '@salesforce/apex/RES_LeadCreateController.createLead';
import getFilteredLeadSourceValues from '@salesforce/apex/RES_LeadCreateController.getFilteredLeadSourceValues';
import getFilteredIdentificationTypeValues from '@salesforce/apex/RES_LeadCreateController.getFilteredIdentificationTypeValues';
import getLeasingLeadSourceValues from '@salesforce/apex/RES_LeadCreateController.getLeasingLeadSourceValues';
import getEventYearValues from '@salesforce/apex/RES_LeadCreateController.getEventYearValues';
import getCityscapeYearValues from '@salesforce/apex/RES_LeadCreateController.getCityscapeYearValues';
import getRecordTypeById from '@salesforce/apex/RES_LeadCreateController.getRecordTypeById';

import HAS_BROKER_LEAD_CREATION from '@salesforce/customPermission/Broker_Lead_Creation';
import USER_ID from '@salesforce/user/Id';
import NAME_FIELD from '@salesforce/schema/User.Name';
import CORPORATE_TITLE_FIELD from '@salesforce/schema/Lead.RES_Corporate_Title__c';

export default class ResLeadCreateModal extends NavigationMixin(LightningElement) {
    @api showButton = false;

    @track showLeadFormModal = false;

    @track _rtId = '';
    @track _rtDevName = '';
    @track _rtName = '';

    // Record-type-aware values; the Apex describe returns every active value regardless of record type.
    @wire(getRecordTypePicklistValues, { recordTypeId: '$_rtId', fieldApiName: CORPORATE_TITLE_FIELD })
    wiredCorporateTitle({ data }) {
        if (data) {
            this.corporateTitleOptions = data.values.map((v) => ({ label: v.label, value: v.value }));
        }
    }

    @track salutationOptions = [];
    @track genderOptions = [];
    @track identificationTypeOptions = [];
    @track corporateTitleOptions = [];
    @track filteredLeadSourceOptions = [];
    @track cityscapeYearOptions = [];
    @track leasingLeadSourceOptions = [];
    @track eventYearOptions = [];
    @track eventYearValue = '';
    @track showEventYear = false;
    @track eventDescriptionValue = '';
    @track typeOfLeaseOptions = [];
    @track typeOfLeaseValue = '';
    @track leaseDescriptionValue = '';

    @track salutationValue = '';
    @track firstNameValue = '';
    @track middleNameValue = '';
    @track lastNameValue = '';
    @track fullArabicNameValue = '';

    @track mobileLocalValue = '';
    @track mobileCountryCode = '+966';
    @track mobileValue = '';

    @track emailValue = '';
    @track leadSourceValue = '';
    @track cityscapeYearValue = '';
    @track genderValue = '';
    @track identificationTypeValue = '';
    @track identificationNumberValue = '';
    @track companyValue = '';
    @track websiteValue = '';
    @track corporateTitleValue = '';
    @track crNumberValue = '';
    @track moveInDateValue = '';
    @track brokerIdValue = '';
    @track existingBuildingValue = '';
    @track leaseExpiryValue = '';

    brokerMatchingInfo = { primaryField: { fieldPath: 'Name' } };
    brokerFilter = {
        criteria: [{ fieldPath: 'LES_Status__c', operator: 'eq', value: 'Active' }]
    };
    @track requiredSpaceValue = '';
    @track requiredSpaceOptions = [];

    @track errors = {};
    @track isSaving = false;
    @track canSeeLeadSource = false;
    @track showCityscapeYear = false;
    @track showIdentificationNumber = false;
    @track currentUserName = '';

    _dataLoaded = false;

    userId = USER_ID;

    @wire(getRecord, { recordId: '$userId', fields: [NAME_FIELD] })
    wiredUser({ data }) {
        if (data) {
            this.currentUserName = getFieldValue(data, NAME_FIELD) || '';
        }
    }

    resetPicklistFieldsOnUi() {
        window.setTimeout(() => {
            const picklistFields = [
                'Salutation',
                'GenderIdentity',
                'LeadSource',
                'LES_Type_of_Lease__c',
                'LES_Required_Space_Range__c',
                'RES_Identification_Type__c',
                'RES_Corporate_Title__c'
            ];

            picklistFields.forEach((fieldName) => {
                const fieldElement = this.template.querySelector(`[data-field="${fieldName}"]`);
                if (fieldElement) {
                    fieldElement.value = '';
                }
            });
        }, 0);
    }

    @wire(CurrentPageReference)
    async pageRefHandler(pageRef) {
        if (!pageRef) {
            return;
        }

        const isLeadNew =
            pageRef.type === 'standard__objectPage' &&
            pageRef.attributes?.objectApiName === 'Lead' &&
            pageRef.attributes?.actionName === 'new';

        if (!isLeadNew || this.showLeadFormModal) {
            return;
        }

        let rtId = pageRef.state?.recordTypeId || pageRef.state?.RecordTypeId || '';

        if (!rtId) {
            try {
                const search = window.location.search + window.location.hash;
                const match = search.match(/[?&#]recordTypeId=([a-zA-Z0-9]{15,18})/i);
                if (match) {
                    rtId = match[1];
                }
            } catch (error) {
                // Ignore URL parsing error.
            }
        }

        if (!this._dataLoaded) {
            await this.loadInitialData();
        }

        await this.openWithRecordType(rtId);
    }

    @api
    async invoke(rtId, rtDevName, rtName) {
        if (this.showLeadFormModal) {
            return;
        }

        const id = (rtId || '').trim();
        const developerName = (rtDevName || '').trim();
        const name = (rtName || '').trim();

        if (!this._dataLoaded) {
            await this.loadInitialData();
        }

        if (id && developerName) {
            this._rtId = id;
            this._rtDevName = developerName;
            this._rtName = name;

            this.clearForm();
            this.showLeadFormModal = true;
        } else {
            await this.openWithRecordType(id);
        }
    }

    @api
    openModal() {
        this.openWithRecordType('');
    }

    connectedCallback() {
        if (!this._dataLoaded) {
            this.loadInitialData();
        }
    }

    async loadInitialData() {
        try {
            const [
                salutationValues,
                genderValues,
                allLeadSourceValues,
                filteredLeadSourceValues,
                identificationTypeValues,
                corporateTitleValues,
                cityscapeYearValues,
                leasingSourceValues,
                eventYearValues,
                typeOfLeaseValues,
                requiredSpaceValues,
                adminUser,
                hasLeadSourceAccess
            ] = await Promise.all([
                getPicklistValues({ fieldApiName: 'Salutation' }),
                getPicklistValues({ fieldApiName: 'GenderIdentity' }),
                getPicklistValues({ fieldApiName: 'LeadSource' }),
                getFilteredLeadSourceValues(),
                getFilteredIdentificationTypeValues(),
                getPicklistValues({ fieldApiName: 'RES_Corporate_Title__c' }),
                getCityscapeYearValues(),
                getLeasingLeadSourceValues(),
                getEventYearValues(),
                getPicklistValues({ fieldApiName: 'LES_Type_of_Lease__c' }),
                getPicklistValues({ fieldApiName: 'LES_Required_Space_Range__c' }),
                isSystemAdmin(),
                hasLeadSourceAccessByRole()
            ]);

            this.salutationOptions = salutationValues || [];
            this.genderOptions = genderValues || [];
            this.identificationTypeOptions = identificationTypeValues || [];
            // Keep the record-type-aware list from the wire; only fall back to all values without a record type.
            if (!this._rtId) {
                this.corporateTitleOptions = corporateTitleValues || [];
            }
            this.cityscapeYearOptions = cityscapeYearValues || [];
            this.leasingLeadSourceOptions = leasingSourceValues || [];
            this.eventYearOptions = eventYearValues || [];
            this.typeOfLeaseOptions = typeOfLeaseValues || [];
            this.requiredSpaceOptions = requiredSpaceValues || [];
            this.canSeeLeadSource = adminUser || hasLeadSourceAccess;

            if (adminUser) {
                this.filteredLeadSourceOptions = allLeadSourceValues || [];
            } else if (hasLeadSourceAccess) {
                this.filteredLeadSourceOptions = filteredLeadSourceValues || [];
            } else {
                this.filteredLeadSourceOptions = [];
            }

            this._dataLoaded = true;
        } catch (error) {
            this.showToast(
                'Error',
                `Failed to load form data: ${this.getErrorMessage(error)}`,
                'error'
            );
        }
    }

    async openWithRecordType(rtId) {
        this._rtId = rtId || '';
        this._rtDevName = '';
        this._rtName = '';

        if (rtId) {
            try {
                const recordType = await getRecordTypeById({ recordTypeId: rtId });

                if (recordType) {
                    this._rtId = recordType.id || rtId;
                    this._rtDevName = recordType.developerName || '';
                    this._rtName = recordType.name || '';
                }
            } catch (error) {
                // Keep recordTypeId minimum so save can still work.
            }
        }

        this.clearForm();
        this.showLeadFormModal = true;
    }

    handleNewClick() {
        this.openModal();
    }

    handleClose() {
        this.showLeadFormModal = false;
        this.dispatchEvent(new CustomEvent('close'));

        this[NavigationMixin.Navigate]({
            type: 'standard__objectPage',
            attributes: {
                objectApiName: 'Lead',
                actionName: 'list'
            },
            state: {
                filterName: 'Recent'
            }
        });
    }

    handleFieldChange(event) {
        const field = event.target.dataset.field;
        const value = event.target.value || '';

        this.setField(field, value);
        this.clearFieldError(field);
    }

    handleBrokerChange(event) {
        this.brokerIdValue = event.detail.recordId || '';
        this.clearFieldError('LES_Broker__c');
    }

    handleMobileChange(event) {
        this.mobileLocalValue = event.detail.phone || '';
        this.mobileCountryCode = event.detail.countryCode || '+966';
        this.mobileValue = event.detail.phone ? (event.detail.fullPhoneNumber || '') : '';
        this.clearFieldError('MobilePhone');
    }

    handleIdentificationTypeChange(event) {
        const value = event.target.value || '';

        this.identificationTypeValue = value;
        this.identificationNumberValue = '';
        this.showIdentificationNumber = value !== '';

        const updatedErrors = { ...this.errors };
        delete updatedErrors.RES_Identification_Type__c;
        delete updatedErrors.RES_Identification_Number__c;
        this.errors = updatedErrors;
    }

    handleLeadSourceChange(event) {
        const value = event.target.value || '';

        this.leadSourceValue = value;
        this.showCityscapeYear = value === 'Cityscape';
        this.showEventYear = this.isLeasing && value === 'Events';
        if (value !== 'Z05') {
            this.moveInDateValue = '';
            this.brokerIdValue = '';
            this.existingBuildingValue = '';
            this.leaseExpiryValue = '';
            this.clearFieldError('LES_Broker__c');
        }
        if (!this.showEventYear) {
            this.eventYearValue = '';
            this.eventDescriptionValue = '';
            this.clearFieldError('LES_Event_Year__c');
        }

        this.clearFieldError('LeadSource');

        if (value !== 'Cityscape') {
            this.cityscapeYearValue = '';
            this.clearFieldError('RES_Cityscape_Year__c');
        }
    }

    handleSave() {
        this.save(false);
    }

    handleSaveAndNew() {
        this.save(true);
    }

    async save(andNew) {
        if (!this.validateForm()) {
            return;
        }

        if (!this._rtId) {
            this.showToast(
                'Error',
                'Record type could not be determined. Please close and try again.',
                'error'
            );
            return;
        }

        this.isSaving = true;

        try {
            const result = await createLead({
                fieldValues: this.buildPayload(),
                recordTypeId: this._rtId
            });

            const fullName =
                result.Name ||
                `${result.FirstName || ''} ${result.LastName || ''}`.trim();

            this.showToast('Success', `Lead "${fullName}" was created.`, 'success');

            if (andNew) {
                this.clearForm();
            } else {
                this.showLeadFormModal = false;

                this.dispatchEvent(
                    new CustomEvent('recordsaved', {
                        detail: {
                            recordId: result.Id
                        }
                    })
                );

                this[NavigationMixin.Navigate]({
                    type: 'standard__recordPage',
                    attributes: {
                        recordId: result.Id,
                        actionName: 'view'
                    }
                });
            }
        } catch (error) {
            this.showToast('Error', this.getErrorMessage(error), 'error');
        } finally {
            this.isSaving = false;
        }
    }

    validateForm() {
        const validationErrors = {};
        let isValid = true;

        if (!this.firstNameValue.trim()) {
            validationErrors.FirstName = 'First Name is required.';
            isValid = false;
        }

        if (!this.lastNameValue.trim()) {
            validationErrors.LastName = 'Last Name is required.';
            isValid = false;
        }

        const mobileComponent = this.template.querySelector('c-res_-country-mobile');

        if (mobileComponent) {
            const mobileValidation = mobileComponent.validate();

            this.mobileLocalValue = mobileComponent.phone || '';
            this.mobileCountryCode = mobileComponent.countryCode || '+966';
            this.mobileValue = mobileComponent.phone ? (mobileComponent.fullPhoneNumber || '') : '';

            if (!mobileValidation.isValid) {
                isValid = false;
            }
        }

        const emailVal = this.emailValue.trim();

        if (emailVal) {
            const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

            if (!emailRegex.test(emailVal)) {
                validationErrors.Email = 'Please enter a valid email address.';
                isValid = false;
            }
        }

        if (this.isLeasing) {
            if (!this.leadSourceValue) {
                validationErrors.LeadSource = 'Lead Source is required.';
                isValid = false;
            }
            if (this.showLeaseDescription && !this.leaseDescriptionValue.trim()) {
                validationErrors.LES_Lease_Description__c = 'Lease Description is required when Type of Lease is Other.';
                isValid = false;
            }
            if (!this.emailValue.trim() && !this.mobileValue) {
                validationErrors.Email = 'Provide at least one of Email or Mobile.';
                isValid = false;
            }
            if (this.showBrokerFields && !this.brokerIdValue) {
                validationErrors.LES_Broker__c = 'Broker Name is required when Lead Source is Broker.';
                isValid = false;
            }
            if (this.showEventYear && !this.eventYearValue) {
                validationErrors.LES_Event_Year__c = 'Event Year is required when Lead Source is Events.';
                isValid = false;
            }
        } else if (this.canSeeLeadSource && !this.leadSourceValue) {
            validationErrors.LeadSource = 'Lead Source is required.';
            isValid = false;
        }

        if (this.showCityscapeYear && !this.cityscapeYearValue) {
            validationErrors.RES_Cityscape_Year__c =
                'Cityscape Year is required when Lead Source is Cityscape.';
            isValid = false;
        }

        if (this.isResidentialIndividual === true) {
            const hasSalutation = !!this.salutationValue;
            const hasGender = !!this.genderValue;
            const isKnownSalutation = this.isMaleSalutation() || this.isFemaleSalutation();
            const selectedGenderLabel = this.getGenderLabelByValue(this.genderValue).toLowerCase();

            if (hasSalutation && !hasGender && !isKnownSalutation) {
                validationErrors.GenderIdentity =
                    'Gender Type is required for the selected Salutation.';
                isValid = false;
            }

            if (!hasSalutation && hasGender) {
                validationErrors.Salutation =
                    'Kindly select the appropriate salutation based on gender.';
                isValid = false;
            }

            if (hasSalutation && hasGender && isKnownSalutation) {
                const isMaleMismatch =
                    selectedGenderLabel === 'male' && !this.isMaleSalutation();

                const isFemaleMismatch =
                    selectedGenderLabel === 'female' && !this.isFemaleSalutation();

                if (isMaleMismatch || isFemaleMismatch) {
                    validationErrors.Salutation =
                        'Kindly select the appropriate salutation based on gender.';
                    isValid = false;
                }
            }

            if (this.showIdentificationNumber) {
                const idType = this.identificationTypeValue;
                const idNumber = this.identificationNumberValue.trim();

                if (!idNumber) {
                    validationErrors.RES_Identification_Number__c =
                        'Identification Number is required.';
                    isValid = false;
                }

                if (idNumber && idType === 'ZIT01') {
                    if (!idNumber.startsWith('1') || !/^\d{10}$/.test(idNumber)) {
                        validationErrors.RES_Identification_Number__c =
                            'National ID must start with 1 and consist of exactly 10 digits.';
                        isValid = false;
                    }
                }

                if (idNumber && idType === 'ZIT02') {
                    if (!idNumber.startsWith('2') || !/^\d{10}$/.test(idNumber)) {
                        validationErrors.RES_Identification_Number__c =
                            'Iqama No. must start with 2 and consist of exactly 10 digits.';
                        isValid = false;
                    }
                }
            }
        } else if (!this.showGender) {
            this.genderValue = '';
        }

        if (this.isCompanyForm === true) {
            if (!this.companyValue.trim()) {
                validationErrors.Company = 'Company is required.';
                isValid = false;
            }
        }

        this.errors = validationErrors;
        return isValid;
    }

    setField(field, value) {
        switch (field) {
            case 'Salutation':
                this.salutationValue = value;
                this.setGenderFromSalutation(value);
                break;
            case 'FirstName':
                this.firstNameValue = value;
                break;
            case 'MiddleName':
                this.middleNameValue = value;
                break;
            case 'LastName':
                this.lastNameValue = value;
                break;
            case 'RES_Full_Arabic_Name__c':
                this.fullArabicNameValue = value;
                break;
            case 'Email':
                this.emailValue = value;
                break;
            case 'LeadSource':
                this.leadSourceValue = value;
                break;
            case 'RES_Cityscape_Year__c':
                this.cityscapeYearValue = value;
                break;
            case 'LES_Event_Year__c':
                this.eventYearValue = value;
                if (!value) {
                    this.eventDescriptionValue = '';
                }
                break;
            case 'LES_Type_of_Lease__c':
                this.typeOfLeaseValue = value;
                if (value !== 'Other') {
                    this.leaseDescriptionValue = '';
                    this.clearFieldError('LES_Lease_Description__c');
                }
                break;
            case 'LES_Lease_Description__c':
                this.leaseDescriptionValue = value;
                this.clearFieldError('LES_Lease_Description__c');
                break;
            case 'LES_Event_Description__c':
                this.eventDescriptionValue = value;
                break;
            case 'GenderIdentity':
                this.genderValue = value;
                break;
            case 'RES_Identification_Type__c':
                this.identificationTypeValue = value;
                break;
            case 'RES_Identification_Number__c':
                this.identificationNumberValue = value;
                break;
            case 'Company':
                this.companyValue = value;
                break;
            case 'Website':
                this.websiteValue = value;
                break;
            case 'RES_Corporate_Title__c':
                this.corporateTitleValue = value;
                break;
            case 'RES_CR_Number__c':
                this.crNumberValue = value;
                break;
            case 'LES_Move_In_Date__c':
                this.moveInDateValue = value;
                break;
            case 'LES_Existing_Building__c':
                this.existingBuildingValue = value;
                break;
            case 'LES_Current_Lease_Expiry__c':
                this.leaseExpiryValue = value;
                break;
            case 'LES_Required_Space_Range__c':
                this.requiredSpaceValue = value;
                break;
            default:
                break;
        }
    }

    setGenderFromSalutation(salutation) {
        if (!this.showGender) {
            this.genderValue = '';
            return;
        }

        if (!salutation) {
            this.genderValue = '';
            this.updateGenderFieldOnUi();
            this.clearFieldError('GenderIdentity');
            this.clearFieldError('Salutation');
            return;
        }

        if (this.isMaleSalutation()) {
            this.genderValue = this.getGenderValueByLabel('Male');
            this.updateGenderFieldOnUi();
            this.clearFieldError('GenderIdentity');
            this.clearFieldError('Salutation');
            return;
        }

        if (this.isFemaleSalutation()) {
            this.genderValue = this.getGenderValueByLabel('Female');
            this.updateGenderFieldOnUi();
            this.clearFieldError('GenderIdentity');
            this.clearFieldError('Salutation');
            return;
        }

        this.clearFieldError('Salutation');
    }

    isMaleSalutation() {
        const salutation = (this.salutationValue || '').toLowerCase();
        return salutation === '0002' || salutation === 'z006' ||
            salutation === 'mr.' || salutation === 'mr' || salutation === 'prince';
    }

    isFemaleSalutation() {
        const salutation = (this.salutationValue || '').toLowerCase();
        return salutation === '0001' || salutation === 'z008' ||
            salutation === 'ms.' || salutation === 'ms' || salutation === 'princess';
    }

    getGenderValueByLabel(label) {
        const matchingOption = this.genderOptions.find(
            (option) => (option.label || '').toLowerCase() === label.toLowerCase()
        );

        return matchingOption ? matchingOption.value : '';
    }

    getGenderLabelByValue(value) {
        const matchingOption = this.genderOptions.find(
            (option) => option.value === value
        );

        return matchingOption ? matchingOption.label : '';
    }

    updateGenderFieldOnUi() {
        window.setTimeout(() => {
            const genderField = this.template.querySelector('[data-field="GenderIdentity"]');
            if (genderField) {
                genderField.value = this.genderValue;
            }
        }, 0);
    }

    buildPayload() {
        const fieldValues = {};

        this.addToPayload(fieldValues, 'Salutation', this.salutationValue);
        this.addToPayload(fieldValues, 'FirstName', this.firstNameValue);
        this.addToPayload(fieldValues, 'MiddleName', this.middleNameValue);
        this.addToPayload(fieldValues, 'LastName', this.lastNameValue);
        this.addToPayload(fieldValues, 'RES_Full_Arabic_Name__c', this.fullArabicNameValue);
        this.addToPayload(fieldValues, 'MobilePhone', this.mobileValue);
        this.addToPayload(fieldValues, 'Email', this.emailValue);
        this.addToPayload(fieldValues, 'LeadSource', this.leadSourceValue);
        this.addToPayload(fieldValues, 'RES_Cityscape_Year__c', this.cityscapeYearValue);

        if (this.showGender) {
            this.addToPayload(fieldValues, 'GenderIdentity', this.genderValue);
        }

        if (this.isResidentialIndividual === true) {
            this.addToPayload(fieldValues, 'RES_Identification_Type__c', this.identificationTypeValue);
            this.addToPayload(fieldValues, 'RES_Identification_Number__c', this.identificationNumberValue);
        }

        if (this.isLeasing) {
            this.addToPayload(fieldValues, 'LES_Type_of_Lease__c', this.typeOfLeaseValue);
            this.addToPayload(fieldValues, 'LES_Lease_Description__c', this.showLeaseDescription ? this.leaseDescriptionValue : '');
        }
        this.addToPayload(fieldValues, 'LES_Event_Year__c', this.eventYearValue);
        this.addToPayload(fieldValues, 'LES_Event_Description__c', this.eventDescriptionValue);

        if (this.isCompanyForm === true) {
            this.addToPayload(fieldValues, 'Company', this.companyValue);
        }

        if (this.isResidentialCompany === true) {
            this.addToPayload(fieldValues, 'Website', this.websiteValue);
            this.addToPayload(fieldValues, 'RES_Corporate_Title__c', this.corporateTitleValue);
        }

        if (this.isLeasing && this.showBrokerFields) {
            this.addToPayload(fieldValues, 'LES_Move_In_Date__c', this.moveInDateValue);
            this.addToPayload(fieldValues, 'LES_Broker__c', this.brokerIdValue);
            this.addToPayload(fieldValues, 'LES_Existing_Building__c', this.existingBuildingValue);
            this.addToPayload(fieldValues, 'LES_Current_Lease_Expiry__c', this.leaseExpiryValue);
        }
        if (this.isLeasing) {
            this.addToPayload(fieldValues, 'LES_Required_Space_Range__c', this.requiredSpaceValue);
        }

        if (this.showCrNumber) {
            this.addToPayload(fieldValues, 'RES_CR_Number__c', this.crNumberValue);
        }

        return fieldValues;
    }

    addToPayload(fieldValues, fieldApiName, value) {
        if (value !== null && value !== undefined && value !== '') {
            fieldValues[fieldApiName] = value;
        }
    }

    clearForm() {
        this.salutationValue = '';
        this.firstNameValue = '';
        this.middleNameValue = '';
        this.lastNameValue = '';
        this.fullArabicNameValue = '';

        this.mobileLocalValue = '';
        this.mobileCountryCode = '+966';
        this.mobileValue = '';

        this.emailValue = '';
        this.leadSourceValue = '';
        this.cityscapeYearValue = '';
        this.eventYearValue = '';
        this.eventDescriptionValue = '';
        this.showEventYear = false;
        this.typeOfLeaseValue = '';
        this.leaseDescriptionValue = '';
        this.genderValue = '';
        this.identificationTypeValue = '';
        this.identificationNumberValue = '';
        this.companyValue = '';
        this.websiteValue = '';
        this.corporateTitleValue = '';
        this.crNumberValue = '';
        this.moveInDateValue = '';
        this.brokerIdValue = '';
        this.existingBuildingValue = '';
        this.leaseExpiryValue = '';
        this.requiredSpaceValue = '';

        this.errors = {};
        this.showCityscapeYear = false;
        this.showIdentificationNumber = false;
        this.isSaving = false;
        this.resetPicklistFieldsOnUi();
    }

    clearFieldError(field) {
        if (!this.errors[field]) {
            return;
        }

        const updatedErrors = { ...this.errors };
        delete updatedErrors[field];
        this.errors = updatedErrors;
    }

    showToast(title, message, variant) {
        this.dispatchEvent(
            new ShowToastEvent({
                title,
                message,
                variant
            })
        );
    }

    getErrorMessage(error) {
        if (error?.body?.message) {
            return error.body.message;
        }

        if (error?.body?.fieldErrors) {
            return Object.values(error.body.fieldErrors)
                .flat()
                .map((fieldError) => fieldError.message)
                .join(', ');
        }

        return error?.message || 'An unexpected error occurred.';
    }

    get normalizedRtDevName() {
        return (this._rtDevName || '').toLowerCase().replaceAll(' ', '_');
    }

    get normalizedRtName() {
        return (this._rtName || '').toLowerCase().replaceAll(' ', '_');
    }

    get formTitle() {
        return `New Lead: ${this._rtName || ''}`;
    }

    get isResidentialIndividual() {
        return (
            this.normalizedRtDevName.includes('residential_individual') ||
            this.normalizedRtName.includes('residential_individual')
        );
    }

    get isResidentialCompany() {
        return (
            this.normalizedRtDevName.includes('residential_company') ||
            this.normalizedRtName.includes('residential_company')
        );
    }

    get showCrNumber() {
        return this.isResidentialCompany === true || this.isLeasing;
    }

    get isLeasing() {
        return this.normalizedRtDevName.startsWith('les_');
    }

    get isCompanyForm() {
        return this.isResidentialCompany || this.isLeasing;
    }

    get showLeadSource() {
        return this.isLeasing || this.canSeeLeadSource;
    }

    get activeLeadSourceOptions() {
        if (!this.isLeasing) {
            return this.filteredLeadSourceOptions;
        }
        // 'Z05' (Broker) is only selectable by users with the Broker Lead Creation custom permission.
        return this.leasingLeadSourceOptions.filter(
            (opt) => opt.value !== 'Z05' || HAS_BROKER_LEAD_CREATION
        );
    }

    get showBrokerFields() {
        return this.isLeasing && this.leadSourceValue === 'Z05';
    }

    get showEventDescription() {
        return this.isLeasing && this.showEventYear;
    }

    get showLeaseDescription() {
        return this.isLeasing && this.typeOfLeaseValue === 'Other';
    }

    // Leasing leads need Email OR Mobile (checked in validate); Residential keeps Mobile mandatory.
    get isMobileRequired() {
        return !this.isLeasing;
    }

    get showGender() {
        return this.isResidentialIndividual || this.isLeasing;
    }
}