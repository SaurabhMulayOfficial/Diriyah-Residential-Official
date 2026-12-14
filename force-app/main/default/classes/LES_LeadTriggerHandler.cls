/**
 * Lead trigger handler for Commercial (Leasing) record types. Invoked by RES_LeadMiddleware.
 * Add leasing lead logic here by calling service classes.
 */
public with sharing class LES_LeadTriggerHandler extends RES_BaseTriggerHandler {

    protected override void beforeInsert() {
        RES_LeadServices.applyDeduplicationRules((List<Lead>) newRecords, 'Commercial Leasing');
        LES_LeadServices.defaultIdentificationType((List<Lead>) newRecords);
    }

    protected override void afterInsert(){
    }

    protected override void beforeUpdate() {
        LES_LeadServices.defaultIdentificationType((List<Lead>) newRecords);
    }

    protected override void afterUpdate() {
    }
}
