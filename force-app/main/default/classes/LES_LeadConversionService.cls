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
// DIR-2485: isConverting tells RES_OpportunityServices which Opportunities are created by this conversion.
public with sharing class LES_LeadConversionService {

    @TestVisible private static final String OPPORTUNITY_START_STAGE = 'Options CL';
    /** True only while Database.convertLead runs; read by RES_OpportunityServices to set Opportunity.LES_Skip_RT_Check__c (DIR-2485). */
    public static Boolean isConverting = false;
    private static final Integer MAX_MESSAGE_LENGTH = 255; // RES_Lead_Conversion_Event__e.Error_Message__c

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
        Map<Id, LES_LeadConversionMatcher.Target> attempted = new Map<Id, LES_LeadConversionMatcher.Target>();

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
            attempted.put(l.Id, target);
        }
        if (converts.isEmpty()) {
            return outcome;
        }

        try {
            isConverting = true;
            outcome.results = Database.convertLead(converts, false, AccessLevel.USER_MODE);
            isConverting = false;
        } catch (Exception ex) {
            isConverting = false;
            for (Id leadId : convertedLeadIds) {
                outcome.failures.put(leadId, withMatchedAccount('Lead conversion failed: ' + ex.getMessage(), attempted.get(leadId)));
            }
            return outcome;
        }
        for (Integer i = 0; i < outcome.results.size(); i++) {
            Database.LeadConvertResult res = outcome.results[i];
            if (!res.isSuccess()) {
                outcome.failures.put(convertedLeadIds[i], withMatchedAccount(
                    res.getErrors().isEmpty() ? 'Lead conversion failed.' : errorText(res.getErrors()[0]),
                    attempted.get(convertedLeadIds[i])));
            }
        }
        return outcome;
    }

    /**
     * Error text for the popup. For a blocked duplicate it lists the existing record(s) first, so the user can see
     * what the lead collides with, followed by the rule's own message.
     */
    @TestVisible
    private static String errorText(Database.Error err) {
        if (!(err instanceof Database.DuplicateError)) {
            return err.getMessage();
        }
        List<String> existing = new List<String>();
        for (Datacloud.MatchResult mr : ((Database.DuplicateError) err).getDuplicateResult().getMatchResults()) {
            for (Datacloud.MatchRecord rec : mr.getMatchRecords()) {
                SObject record = rec.getRecord();
                existing.add(record.getSObjectType() + ' ' + record.get('Name') + ' (' + record.get('Id') + ')');
            }
        }
        return existing.isEmpty() ? err.getMessage() : 'Duplicate of existing ' + String.join(existing, ', ') + '. ' + err.getMessage();
    }

    /**
     * Tells the user which existing Account the lead was being attached to, so the Account can be found and fixed.
     * The platform event message is limited to 255 characters: the Account details are kept and the error is shortened.
     */
    @TestVisible
    private static String withMatchedAccount(String message, LES_LeadConversionMatcher.Target target) {
        if (target == null || target.accountId == null) {
            return message;
        }
        String details = ' Matched existing account: ' + target.accountName + ' (' + target.accountId + ').';
        Integer room = MAX_MESSAGE_LENGTH - details.length();
        String base = message != null && message.length() > room ? message.left(Math.max(room - 3, 0)) + '...' : message;
        return base + details;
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
            evt.Error_Message__c = failures.get(leadId).left(MAX_MESSAGE_LENGTH);
            events.add(evt);
        }
        try {
            EventBus.publish(events);
        } catch (Exception ex) {
            System.debug(LoggingLevel.ERROR, 'Failure event publish failed: ' + ex.getMessage());
        }
    }
}
