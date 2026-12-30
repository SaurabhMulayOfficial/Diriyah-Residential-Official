import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getMyApprovals from '@salesforce/apex/RES_MyApprovalsController.getMyApprovals';
import submitDecision from '@salesforce/apex/RES_MyApprovalsController.submitDecision';
import getPickerConfig from '@salesforce/apex/RES_MyApprovalsController.getPickerConfig';
import submitBulkDecision from '@salesforce/apex/RES_MyApprovalsController.submitBulkDecision';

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
    /** My Approvals page mode: object picklist + bulk approve/reject. Off on record pages. */
    @api showObjectPicker = false;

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

    // object picker + bulk state
    objectOptions = [];
    selectedObject = '';
    batchSize = 10;
    maxSelection = 50;
    selectedIds = [];
    showBulkModal = false;
    bulkDecision;
    bulkComments = '';
    isBulkSubmitting = false;
    bulkProgress = '';
    bulkError;
    bulkFailures = [];

    connectedCallback() {
        // 'All' scope tab is hidden for now, so always start in record scope.
        if (this.showObjectPicker) {
            this.scope = 'OBJECT';
            this.loadPicker();
            return;
        }
        this.scope = this.recordId ? 'RECORD' : undefined;
        this.load();
    }

    async loadPicker() {
        this.isLoading = true;
        try {
            const cfg = await getPickerConfig();
            this.objectOptions = cfg.objects || [];
            this.batchSize = cfg.batchSize || this.batchSize;
            this.maxSelection = cfg.maxSelection || this.maxSelection;
        } catch (e) {
            this.errorMessage = this.reduceError(e);
        } finally {
            this.isLoading = false;
        }
    }

    // ----------------------------------------------------------- object picker
    get pickerOptions() {
        return this.objectOptions.map((o) => ({
            value: o.value,
            label: o.label + ' (' + o.pendingCount + ')'
        }));
    }
    get pickerPlaceholder() {
        return 'Select an object…';
    }
    get awaitingObject() {
        return this.showObjectPicker && !this.selectedObject;
    }
    get headTitle() {
        return this.showObjectPicker ? this.cardTitle || 'My Approvals' : 'My Pending Approvals';
    }
    get showTotal() {
        return !this.awaitingObject;
    }
    async handleObjectChange(event) {
        this.selectedObject = event.detail.value;
        this.items = [];
        this.selectedIds = [];
        this.stepFilter = 'ALL';
        this.searchTerm = '';
        await this.load();
    }

    // ---------------------------------------------------------------- loading
    async load() {
        this.isLoading = true;
        this.errorMessage = undefined;
        try {
            // On a record page the list must always stay pinned to this record,
            // regardless of what a previous response reported.
            const onRecordPage = !this.showObjectPicker && !!this.recordId;
            const res = await getMyApprovals({
                recordId: this.showObjectPicker ? null : this.recordId || null,
                objectApiName: this.selectedObject || this.objectApiName || null,
                scope: onRecordPage ? 'RECORD' : this.scope || null
            });
            this.items = res.items || [];
            const live = new Set(this.items.map((i) => i.id));
            this.selectedIds = this.selectedIds.filter((id) => live.has(id));
            this.scope = onRecordPage ? 'RECORD' : res.scope;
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
        if (this.awaitingObject) {
            // No object chosen yet: refresh only the picker counts, never the list.
            this.items = [];
            this.loadPicker();
            return;
        }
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
        // Step chips only make sense for the multi-record list, not a single record page.
        if (!this.showObjectPicker || this.awaitingObject || chips.length < 2) return [];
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
                    isChecked: this.selectedIds.includes(i.id),
                    cardClass: 'card' + (i.isOverdue ? ' card-overdue' : '') + (this.selectedIds.includes(i.id) ? ' card-selected' : '')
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
        return !this.isLoading && !this.errorMessage && !this.awaitingObject && !this.hasCards;
    }
    get emptyText() {
        return this.items.length && !this.hasCards
            ? 'No approvals match your filters.'
            : "You're all caught up — nothing is waiting for your decision.";
    }

    // ---------------------------------------------------------- bulk selection
    get bulkEnabled() {
        // Bulk approve/reject is switched off in the UI. To re-enable, return this.showObjectPicker.
        return false;
    }
    get selectedCount() {
        return this.selectedIds.length;
    }
    get hasSelection() {
        return this.selectedIds.length > 0;
    }
    get noSelection() {
        return this.selectedIds.length === 0;
    }
    get selectionLabel() {
        return this.selectedCount + ' of max ' + this.maxSelection + ' selected';
    }
    get allVisibleSelected() {
        const visible = this.cards;
        return visible.length > 0 && visible.every((c) => this.selectedIds.includes(c.id));
    }
    get limitNote() {
        return (
            'Up to ' + this.maxSelection + ' per action, processed in batches of ' + this.batchSize +
            ' to stay within Salesforce governor limits.'
        );
    }
    handleToggleOne(event) {
        event.stopPropagation();
        const id = event.currentTarget.dataset.id;
        if (event.target.checked) {
            if (this.selectedIds.length >= this.maxSelection) {
                event.target.checked = false;
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: 'Selection limit reached',
                        message: 'You can select up to ' + this.maxSelection + ' approvals at a time.',
                        variant: 'warning'
                    })
                );
                return;
            }
            this.selectedIds = [...this.selectedIds, id];
        } else {
            this.selectedIds = this.selectedIds.filter((x) => x !== id);
        }
    }
    handleToggleAll(event) {
        if (event.target.checked) {
            const ids = this.cards.map((c) => c.id).slice(0, this.maxSelection);
            this.selectedIds = ids;
            if (this.cards.length > this.maxSelection) {
                this.dispatchEvent(
                    new ShowToastEvent({
                        title: 'Selection capped',
                        message: 'Only the first ' + this.maxSelection + ' approvals were selected (limit per action).',
                        variant: 'info'
                    })
                );
            }
        } else {
            this.selectedIds = [];
        }
    }
    handleClearSelection() {
        this.selectedIds = [];
    }
    stopClick(event) {
        event.stopPropagation();
    }

    // -------------------------------------------------------------- bulk modal
    handleBulkApprove() {
        this.openBulk('Approve');
    }
    handleBulkReject() {
        this.openBulk('Reject');
    }
    openBulk(decision) {
        this.bulkDecision = decision;
        this.bulkComments = '';
        this.bulkError = undefined;
        this.bulkFailures = [];
        this.bulkProgress = '';
        this.showBulkModal = true;
    }
    handleCloseBulk() {
        if (this.isBulkSubmitting) return;
        this.showBulkModal = false;
    }
    handleBulkComments(event) {
        this.bulkComments = event.target.value;
    }
    get bulkIsReject() {
        return this.bulkDecision === 'Reject';
    }
    get bulkTitle() {
        return (this.bulkIsReject ? 'Reject ' : 'Approve ') + this.selectedCount + (this.selectedCount === 1 ? ' approval' : ' approvals');
    }
    get bulkCommentLabel() {
        return this.bulkIsReject ? 'Comments (required, applied to all)' : 'Comments (optional, applied to all)';
    }
    get bulkBatchCount() {
        return Math.ceil(this.selectedCount / this.batchSize);
    }
    get bulkSubmitLabel() {
        if (this.isBulkSubmitting) return this.bulkProgress || 'Submitting…';
        return (this.bulkIsReject ? 'Reject ' : 'Approve ') + this.selectedCount;
    }
    get bulkSubmitClass() {
        return 'btn btn-primary' + (this.bulkIsReject ? ' btn-danger' : '');
    }
    get hasBulkFailures() {
        return this.bulkFailures.length > 0;
    }

    async handleBulkSubmit() {
        if (this.bulkIsReject && !this.bulkComments.trim()) {
            this.bulkError = 'Please add a comment explaining the rejection.';
            return;
        }
        this.isBulkSubmitting = true;
        this.bulkError = undefined;
        this.bulkFailures = [];

        const titles = {};
        this.items.forEach((i) => {
            titles[i.id] = i.relatedRecordName || i.name;
        });
        const ids = [...this.selectedIds];
        const total = ids.length;
        let done = 0;
        let ok = 0;
        const failures = [];
        try {
            // One Apex transaction per chunk keeps every batch inside its own governor limits.
            for (let i = 0; i < ids.length; i += this.batchSize) {
                const chunk = ids.slice(i, i + this.batchSize);
                this.bulkProgress = 'Processing ' + Math.min(done + chunk.length, total) + ' of ' + total + '…';
                // eslint-disable-next-line no-await-in-loop
                const res = await submitBulkDecision({
                    workItemIds: chunk,
                    decision: this.bulkDecision,
                    comments: this.bulkComments
                });
                if (!res.results || !res.results.length) {
                    chunk.forEach((id) => failures.push({ id, title: titles[id] || id, message: res.message }));
                } else {
                    res.results.forEach((r) => {
                        if (r.isSuccess) {
                            ok += 1;
                        } else {
                            failures.push({ id: r.workItemId, title: titles[r.workItemId] || r.workItemId, message: r.message });
                        }
                    });
                }
                done += chunk.length;
            }
        } catch (e) {
            this.bulkError = this.reduceError(e);
        } finally {
            this.isBulkSubmitting = false;
            this.bulkProgress = '';
        }

        this.bulkFailures = failures;
        if (ok > 0) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: this.bulkIsReject ? 'Rejected' : 'Approved',
                    message: ok + ' of ' + total + ' approvals processed' + (failures.length ? '; ' + failures.length + ' failed.' : '.'),
                    variant: failures.length ? 'warning' : 'success'
                })
            );
            this.dispatchEvent(new CustomEvent('decision', { detail: { bulk: true } }));
        }
        await this.load();
        if (!failures.length && !this.bulkError) {
            this.showBulkModal = false;
        }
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
