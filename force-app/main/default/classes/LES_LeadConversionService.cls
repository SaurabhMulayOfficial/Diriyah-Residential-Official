/**
 * Commercial Leasing (LES_*) lead conversion logic (DIR-2069 / DIR-2403), called from RES_LeadConversionQueueable.
 *
 *   convert()          - matches an existing Account / Contact (LES_LeadConversionMatcher), converts the leads and
 *                        returns the results plus a message for every lead that could not be converted.
 *   alignOpportunities - Database.convertLead cannot set the Opportunity record type, so it is aligned to the Lead
 *                        (Government / Non-Government) and the Opportunity starts at "Options CL".
 *   publishFailures    - tells the conversion popup why a conversion failed.
 *
 * All queries live in the DAO layer; Residential leads do not use this class.
 */
public with sharing class LES_LeadConversionService {

    @TestVisible private static final String OPPORTUNITY_START_STAGE = 'Options CL';

    public class Outcome {
        public List<Database.LeadConvertResult> results = new List<Database.LeadConvertResult>();
        public Map<Id, String> failures = new Map<Id, String>(); // Lead Id -> message for the popup
    }

    public static Outcome convert(List<Lead> leads) {
        Outcome outcome = new Outcome();
        if (leads == null || leads.isEmpty()) {
            return outcome;
        }
        Map<Id, LES_LeadConversionMatcher.Target> targets = LES_LeadConversionMatcher.resolve(leads);
        String convertedStatus = new RES_LeadDAOLayer().getConvertedStatusLabel('Converted');

        List<Database.LeadConvert> converts = new List<Database.LeadConvert>();
        List<Id> convertedLeadIds = new List<Id>();
        for (Lead l : leads) {
            LES_LeadConversionMatcher.Target target = targets.get(l.Id);
            if (target.error != null) {
                outcome.failures.put(l.Id, target.error);
                continue;
            }
            Database.LeadConvert lc = new Database.LeadConvert();
            lc.setLeadId(l.Id);
            lc.setConvertedStatus(convertedStatus);
            if (target.accountId != null) {
                lc.setAccountId(target.accountId);
            }
            if (target.contactId != null) {
                lc.setContactId(target.contactId);
            }
            lc.setOwnerId(l.OwnerId);
            converts.add(lc);
            convertedLeadIds.add(l.Id);
        }
        if (converts.isEmpty()) {
            return outcome;
        }

        try {
            outcome.results = Database.convertLead(converts, false, AccessLevel.USER_MODE);
        } catch (Exception ex) {
            for (Id leadId : convertedLeadIds) {
                outcome.failures.put(leadId, 'Lead conversion failed: ' + ex.getMessage());
            }
            return outcome;
        }
        for (Integer i = 0; i < outcome.results.size(); i++) {
            Database.LeadConvertResult res = outcome.results[i];
            if (!res.isSuccess()) {
                outcome.failures.put(convertedLeadIds[i],
                    res.getErrors().isEmpty() ? 'Lead conversion failed.' : res.getErrors()[0].getMessage());
            }
        }
        return outcome;
    }

    public static void alignOpportunities(List<Lead> leads, List<Database.LeadConvertResult> results) {
        Map<Id, String> leadRecordTypeName = new Map<Id, String>();
        for (Lead l : leads) {
            if (LES_LeadConversionMatcher.isLeasingLead(l)) {
                leadRecordTypeName.put(l.Id, l.RecordType.DeveloperName);
            }
        }
        if (leadRecordTypeName.isEmpty() || results == null) {
            return;
        }
        Map<String, Schema.RecordTypeInfo> opportunityRts = Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName();
        List<Opportunity> toUpdate = new List<Opportunity>();
        for (Database.LeadConvertResult res : results) {
            if (!res.isSuccess() || res.getOpportunityId() == null || !leadRecordTypeName.containsKey(res.getLeadId())) {
                continue;
            }
            Schema.RecordTypeInfo info = opportunityRts.get(leadRecordTypeName.get(res.getLeadId()));
            if (info != null) {
                toUpdate.add(new Opportunity(
                    Id = res.getOpportunityId(), RecordTypeId = info.getRecordTypeId(), StageName = OPPORTUNITY_START_STAGE
                ));
            }
        }
        if (!toUpdate.isEmpty()) {
            try {
                Database.update(toUpdate, false);
            } catch (Exception ex) {
                System.debug(LoggingLevel.ERROR, 'Opportunity record type alignment failed: ' + ex.getMessage());
            }
        }
    }

    public static void publishFailures(Map<Id, String> failures) {
        if (failures == null || failures.isEmpty()) {
            return;
        }
        List<RES_Lead_Conversion_Event__e> events = new List<RES_Lead_Conversion_Event__e>();
        for (Id leadId : failures.keySet()) {
            RES_Lead_Conversion_Event__e evt = new RES_Lead_Conversion_Event__e();
            evt.Lead_Id__c = String.valueOf(leadId);
            evt.Converted_By__c = UserInfo.getUserId();
            evt.Error_Message__c = failures.get(leadId).left(255);
            events.add(evt);
        }
        try {
            EventBus.publish(events);
        } catch (Exception ex) {
            System.debug(LoggingLevel.ERROR, 'Failure event publish failed: ' + ex.getMessage());
        }
    }
}
