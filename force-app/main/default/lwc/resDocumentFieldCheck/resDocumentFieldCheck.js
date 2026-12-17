import { LightningElement, api, wire } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import { NavigationMixin } from 'lightning/navigation';
import checkRecord from '@salesforce/apex/RES_DocumentFieldCheckController.checkRecord';

export default class ResDocumentFieldCheck extends NavigationMixin(LightningElement) {
    @api recordId;
    @api objectApiName;
    @api cardTitle = 'Document Readiness';
    @api hideWhenComplete = false;
    @api showConfigIssues = false;
    @api startCollapsed = false;

    result;
    errorMessage;
    isLoading = true;
    _lastModified;
    _expanded;

    // Re-run the check whenever the record itself is saved (related-record edits need the refresh button)
    @wire(getRecord, { recordId: '$recordId', optionalFields: '$modifiedField' })
    wiredRecord({ data }) {
        if (data) {
            const stamp = data.lastModifiedDate;
            if (this._lastModified !== stamp) {
                this._lastModified = stamp;
                this.runCheck();
            }
        }
    }

    get modifiedField() {
        return this.objectApiName ? [`${this.objectApiName}.LastModifiedDate`] : undefined;
    }

    async runCheck() {
        this.isLoading = true;
        try {
            this.result = await checkRecord({ recordId: this.recordId });
            this.errorMessage = undefined;
        } catch (e) {
            this.result = undefined;
            this.errorMessage = e?.body?.message || e?.message || 'Unknown error';
        } finally {
            this.isLoading = false;
        }
    }

    get isExpanded() {
        return this._expanded === undefined ? !this.startCollapsed : this._expanded;
    }

    get toggleIcon() {
        return this.isExpanded ? 'utility:chevronup' : 'utility:chevrondown';
    }

    get toggleLabel() {
        return this.isExpanded ? 'Hide details' : 'Show details';
    }

    handleToggle() {
        this._expanded = !this.isExpanded;
    }

    handleRefresh() {
        this.runCheck();
    }

    handleOpenRecord(event) {
        event.preventDefault();
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: event.currentTarget.dataset.id, actionName: 'view' }
        });
    }

    get missing() {
        return this.result?.missing || [];
    }

    get errorCount() {
        return this.missing.filter((m) => m.severity === 'Error').length;
    }

    get warningCount() {
        return this.missing.filter((m) => m.severity === 'Warning').length;
    }

    get infoCount() {
        return this.missing.filter((m) => m.severity === 'Info').length;
    }

    get isComplete() {
        return !this.isLoading && !this.errorMessage && this.result && this.errorCount + this.warningCount === 0;
    }

    get hasNothingConfigured() {
        return this.isComplete && this.result.checkedCount === 0;
    }

    get hidden() {
        return this.hideWhenComplete && this.isComplete && !this.hasConfigIssues;
    }

    get hasMissing() {
        return this.missing.length > 0;
    }

    get hasConfigIssues() {
        return this.showConfigIssues && (this.result?.configIssues?.length || 0) > 0;
    }

    get configIssues() {
        return this.result?.configIssues || [];
    }

    get statusLabel() {
        if (this.errorCount) {
            return `${this.errorCount} required field${this.errorCount > 1 ? 's' : ''} missing`;
        }
        if (this.warningCount) {
            return `${this.warningCount} warning${this.warningCount > 1 ? 's' : ''}`;
        }
        return 'Ready for document generation';
    }

    get badgeClass() {
        if (this.errorCount) return 'slds-badge slds-theme_error';
        if (this.warningCount) return 'slds-badge slds-theme_warning';
        return 'slds-badge slds-theme_success';
    }

    get sections() {
        const bySection = new Map();
        this.missing.forEach((m, i) => {
            if (!bySection.has(m.section)) bySection.set(m.section, []);
            bySection.get(m.section).push({
                ...m,
                key: `${m.attribute}-${i}`,
                iconName: m.severity === 'Error' ? 'utility:error' : m.severity === 'Info' ? 'utility:info' : 'utility:warning',
                iconVariant: m.severity === 'Error' ? 'error' : m.severity === 'Info' ? '' : 'warning',
                hasChildren: !!m.childObject && (m.sampleRecordIds || []).length > 0,
                detail: this.buildDetail(m),
                samples: (m.sampleRecordIds || []).map((id, n) => ({ id, label: `#${n + 1}` }))
            });
        });
        return [...bySection.entries()].map(([name, items]) => ({ name, items, title: `${name} (${items.length})` }));
    }

    buildDetail(m) {
        const parts = [];
        if (m.childObject) parts.push(`${m.missingCount} of ${m.totalCount} ${m.childObject} records`);
        if (m.reason) parts.push(m.reason);
        if (m.path && m.path.includes('.')) parts.push(`via ${m.path.split('.').slice(0, -1).join(' › ')}`);
        if (m.attribute) parts.push(m.attribute);
        return parts.join(' · ');
    }
}