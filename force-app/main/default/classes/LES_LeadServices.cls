/**
 * Service class for Commercial Leasing (LES_*) leads. Called from LES_LeadTriggerHandler - the handler only delegates.
 */
public with sharing class LES_LeadServices {

    @TestVisible private static final String COMMERCIAL_REGISTRATION_TYPE = 'ZIT04';

    /**
     * DIR-2069 AC02: CR is optional at conversion, but the Account validation rule RES_Validation_on_Identification_Type
     * rejects a CR number without an Identification Type. A CR number on a leasing lead is therefore stamped as
     * "Commercial Registration No." (ZIT04) so that it carries over to the Account instead of blocking the conversion.
     */
    public static void defaultIdentificationType(List<Lead> leads) {
        for (Lead l : leads) {
            if (String.isNotBlank(l.RES_CR_Number__c) && String.isBlank(l.RES_Identification_Type__c)) {
                l.RES_Identification_Type__c = COMMERCIAL_REGISTRATION_TYPE;
            }
        }
    }
}
