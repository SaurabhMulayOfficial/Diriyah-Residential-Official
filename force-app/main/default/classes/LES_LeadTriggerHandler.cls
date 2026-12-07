/**
 * Lead trigger handler for Commercial (Leasing) record types. Invoked by RES_LeadMiddleware.
 * Add leasing lead logic here by calling service classes.
 */
public with sharing class LES_LeadTriggerHandler extends RES_BaseTriggerHandler {

    protected override void beforeInsert() {
        RES_LeadServices.applyDeduplicationRules((List<Lead>) newRecords, 'Commercial Leasing');
    }

    protected override void afterInsert(){
        RES_LeadServices.updateRoutingRecordResults();
        RES_LeadServices.processDuplicationEmails();
    }

    protected override void beforeUpdate() {
    }

    protected override void afterUpdate() {
    }
}
