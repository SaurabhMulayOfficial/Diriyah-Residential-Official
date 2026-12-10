/**
 * Lead trigger handler for Commercial (Leasing) record types. Invoked by RES_LeadMiddleware.
 * Add leasing lead logic here by calling service classes.
 */
public with sharing class LES_LeadTriggerHandler extends RES_BaseTriggerHandler {

    protected override void beforeInsert() {
        RES_LeadServices.applyDeduplicationRules((List<Lead>) newRecords, 'Commercial Leasing');
        defaultIdentificationType((List<Lead>) newRecords);
    }

    protected override void afterInsert(){
    }

    protected override void beforeUpdate() {
        defaultIdentificationType((List<Lead>) newRecords);
    }

    protected override void afterUpdate() {
    }

    /**
     * DIR-2069 AC02: CR is optional at conversion, but the Account validation rule
     * RES_Validation_on_Identification_Type rejects a CR number without an Identification Type.
     * A CR number on a leasing lead is therefore stamped as "Commercial Registration No." (ZIT04)
     * so it carries over to the Account instead of blocking the conversion.
     */
    private static void defaultIdentificationType(List<Lead> leads) {
        for (Lead l : leads) {
            if (String.isNotBlank(l.RES_CR_Number__c) && String.isBlank(l.RES_Identification_Type__c)) {
                l.RES_Identification_Type__c = 'ZIT04';
            }
        }
    }
}
