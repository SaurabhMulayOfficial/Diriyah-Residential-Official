/**
 * Controller for the lesQuoteCreate LWC (Create New Quote action on Opportunity).
 * Resolves the Quote record type that matches an Opportunity record type.
 */
public with sharing class LES_QuoteCreateController {

    /**
     * Returns the Id of the Quote record type with the given developer name,
     * only if it is available to the running user. Returns null otherwise.
     */
    @AuraEnabled(cacheable=true)
    public static Id getQuoteRecordTypeId(String developerName) {
        if (String.isBlank(developerName)) {
            return null;
        }
        Schema.RecordTypeInfo recordTypeInfo =
            Schema.SObjectType.Quote.getRecordTypeInfosByDeveloperName().get(developerName);
        return (recordTypeInfo != null && recordTypeInfo.isAvailable()) ? recordTypeInfo.getRecordTypeId() : null;
    }
}