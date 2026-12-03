import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getMyApprovals from '@salesforce/apex/RES_MyApprovalsController.getMyApprovals';
import submitDecision from '@salesforce/apex/RES_MyApprovalsController.submitDecision';

const MINUTE = 60 * 1000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

function humanize(ms) {
    const abs = Math.abs(ms);
    if (abs < HOUR) return Math.max(1, Math.round(abs / MINUTE)) + 'm';
    if (abs < DAY) return Math.round(abs / HOUR) + 'h';
    return Math.round(abs / DAY) + 'd';
}

export default class ResMyApprovals extends NavigationMixin(LightningElement) {
    @api recordId;
    @api objectApiName;
    @api cardTitle = 'My Pending Approvals';
    @api defaultScope = 'RECORD';

    items = [];
    isLoading = true;
    errorMessage;
    scope;
    objectLabel;
    hasRecordContext = false;
    searchTerm = '';
    stepFilter = 'ALL';

    // modal state
    selected;
    decision;
    comments = '';
    isSubmitting = false;
    modalError;

    connectedCallback() {
        // 'All' scope tab is hidden for now, so always start in record scope.
        this.scope = this.recordId ? 'RECORD' : undefined;
        this.load();
    }

    // ---------------------------------------------------------------- loading
    async load() {
        this.isLoading = true;
        this.errorMessage = undefined;
        try {
            const res = await getMyApprovals({
                recordId: this.recordId || null,
                objectApiName: this.objectApiName || null,
                scope: this.scope || null
            });
            this.items = res.items || [];
            this.scope = res.scope;
            this.objectLabel = res.objectLabel;
            this.hasRecordContext = res.hasRecordContext;
            if (this.stepFilter !== 'ALL' && !this.items.some((i) => i.stepName === this.stepFilter)) {
                this.stepFilter = 'ALL';
            }
        } catch (e) {
            this.errorMessage = this.reduceError(e);
        } finally {
            this.isLoading = false;
        }
    }

    handleRefresh() {
        this.load();
    }

    // --------------------------------------------------------------- scope bar
    // Temporarily disabled: the "All <object>" tab is hidden. Flip to
    // `this.hasRecordContext` to bring it back.
    get showScopeToggle() {
        return false;
    }
    get isRecordScope() {
        return this.scope === 'RECORD';
    }
    get isObjectScope() {
        return this.scope === 'OBJECT';
    }
    get recordScopeClass() {
        return 'seg-btn' + (this.isRecordScope ? ' seg-active' : '');
    }
    get objectScopeClass() {
        return 'seg-btn' + (this.isObjectScope ? ' seg-active' : '');
    }
    get objectScopeLabel() {
        return 'All ' + (this.objectLabel || 'records');
    }
    handleScopeRecord() {
        this.setScope('RECORD');
    }
    handleScopeObject() {
        this.setScope('OBJECT');
    }
    setScope(next) {
        if (this.scope === next) return;
        this.scope = next;
        this.load();
    }

    // ----------------------------------------------------------- filter + list
    handleSearch(event) {
        this.searchTerm = (event.target.value || '').toLowerCase();
    }

    get stepChips() {
        const counts = {};
        this.items.forEach((i) => {
            const k = i.stepName || 'General';
            counts[k] = (counts[k] || 0) + 1;
        });
        const chips = Object.keys(counts).sort().map((k) => ({
            key: k,
            label: k.replace(/^Approval Sent to /i, ''),
            count: counts[k],
            cls: 'chip' + (this.stepFilter === k ? ' chip-active' : '')
        }));
        if (chips.length < 2) return [];
        return [
            { key: 'ALL', label: 'All', count: this.items.length, cls: 'chip' + (this.stepFilter === 'ALL' ? ' chip-active' : '') },
            ...chips
        ];
    }
    get hasChips() {
        return this.stepChips.length > 0;
    }
    handleChip(event) {
        this.stepFilter = event.currentTarget.dataset.key;
    }

    get cards() {
        const now = Date.now();
        return this.items
            .filter((i) => this.stepFilter === 'ALL' || (i.stepName || 'General') === this.stepFilter)
            .filter((i) => {
                if (!this.searchTerm) return true;
                return [i.relatedRecordName, i.stepName, i.relatedObjectLabel, i.name, i.requestRemarks]
                    .filter(Boolean)
                    .some((v) => v.toLowerCase().includes(this.searchTerm));
            })
            .map((i) => {
                const age = now - new Date(i.createdDate).getTime();
                let sla = null;
                if (i.slaEndDate) {
                    const diff = new Date(i.slaEndDate).getTime() - now;
                    sla = diff < 0 ? 'Overdue ' + humanize(diff) : 'Due in ' + humanize(diff);
                }
                return {
                    ...i,
                    title: i.relatedRecordName || i.name,
                    step: i.stepName ? i.stepName.replace(/^Approval Sent to /i, '') : 'Approval',
                    ageLabel: humanize(age) + ' ago',
                    slaLabel: sla,
                    slaClass: 'sla' + (i.isOverdue ? ' sla-overdue' : ''),
                    viaLabel: i.assignedViaGroup && i.assignedToName ? 'via ' + i.assignedToName : 'Assigned to you',
                    cardClass: 'card' + (i.isOverdue ? ' card-overdue' : '')
                };
            });
    }
    get hasCards() {
        return this.cards.length > 0;
    }
    get totalLabel() {
        const n = this.items.length;
        return n === 1 ? '1 pending' : n + ' pending';
    }
    get isEmpty() {
        return !this.isLoading && !this.errorMessage && !this.hasCards;
    }
    get emptyText() {
        return this.items.length && !this.hasCards
            ? 'No approvals match your filters.'
            : "You're all caught up — nothing is waiting for your decision.";
    }

    // -------------------------------------------------------------- navigation
    handleOpenRecord(event) {
        event.stopPropagation();
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: event.currentTarget.dataset.recordId, actionName: 'view' }
        });
    }

    // ------------------------------------------------------------------- modal
    handleCardClick(event) {
        const id = event.currentTarget.dataset.id;
        this.selected = this.cards.find((c) => c.id === id);
        this.decision = undefined;
        this.comments = '';
        this.modalError = undefined;
    }
    get showModal() {
        return !!this.selected;
    }
    get approveClass() {
        return 'decision decision-approve' + (this.decision === 'Approve' ? ' decision-on' : '');
    }
    get rejectClass() {
        return 'decision decision-reject' + (this.decision === 'Reject' ? ' decision-on' : '');
    }
    get commentLabel() {
        return this.decision === 'Reject' ? 'Comments (required)' : 'Comments (optional)';
    }
    get submitDisabled() {
        return this.isSubmitting || !this.decision;
    }
    get submitLabel() {
        if (this.isSubmitting) return 'Submitting…';
        return this.decision ? 'Submit ' + (this.decision === 'Approve' ? 'Approval' : 'Rejection') : 'Choose a decision';
    }
    get submitClass() {
        return 'btn btn-primary' + (this.decision === 'Reject' ? ' btn-danger' : '');
    }
    handleChooseApprove() {
        this.decision = 'Approve';
        this.modalError = undefined;
    }
    handleChooseReject() {
        this.decision = 'Reject';
        this.modalError = undefined;
    }
    handleComments(event) {
        this.comments = event.target.value;
    }
    handleCloseModal() {
        if (this.isSubmitting) return;
        this.selected = undefined;
    }
    handleModalKey(event) {
        if (event.key === 'Escape') this.handleCloseModal();
    }
    stop(event) {
        event.stopPropagation();
    }

    async handleSubmit() {
        if (this.decision === 'Reject' && !this.comments.trim()) {
            this.modalError = 'Please add a comment explaining the rejection.';
            return;
        }
        this.isSubmitting = true;
        this.modalError = undefined;
        try {
            const res = await submitDecision({
                workItemId: this.selected.id,
                decision: this.decision,
                comments: this.comments
            });
            if (res.isSuccess) {
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: this.decision === 'Approve' ? 'Approved' : 'Rejected',
                        message: (this.selected.title || 'Approval') + ' — your decision was recorded.',
                        variant: 'success'
                    })
                );
                this.selected = undefined;
                this.dispatchEvent(new CustomEvent('decision', { detail: { recordId: this.recordId } }));
                await this.load();
            } else {
                this.modalError = res.message;
            }
        } catch (e) {
            this.modalError = this.reduceError(e);
        } finally {
            this.isSubmitting = false;
        }
    }

    reduceError(e) {
        if (e && e.body && e.body.message) return e.body.message;
        if (e && e.message) return e.message;
        return 'Something went wrong. Please try again.';
    }
}
