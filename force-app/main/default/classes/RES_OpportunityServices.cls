/**
 * Opportunity trigger services: soft hold on Reservation, Commercial Leasing Proposal -> Reservation gate
 * and the conversion flag that exempts lead-conversion Opportunities from the record type check (DIR-2485).
 */
public with sharing class RES_OpportunityServices {
    public RES_OpportunityServices() {}

    
    public static void applySoftHoldOnProducts(List<Opportunity> opportunityList, Map<Id, Opportunity> oldMap){
        List<Opportunity> eligibleOpportunities = new List<Opportunity>();

        for(Opportunity opp: opportunityList){
            if(opp.StageName != oldMap.get(opp.Id).StageName && opp.StageName == 'Reservation'){
                eligibleOpportunities.add(opp);
            }
        }

        if(eligibleOpportunities.size() > 0){
            RES_ProductOrchestrator.applySoftHold(eligibleOpportunities);
        }
    }

    // DIR-2485: Database.convertLead cannot set the Opportunity record type, so conversion-created Opportunities are
    // exempt from LES_Opportunity_RT_Match_Lead_RT (LES_LeadConversionService aligns the record type afterwards).
    public static void flagConversionOpportunities(List<Opportunity> newOpps) {
        if (!LES_LeadConversionService.isConverting) {
            return;
        }
        for (Opportunity o : newOpps) {
            o.LES_Skip_RT_Check__c = true;
        }
    }

    // ---- Stage gate: Non-Government Commercial Leasing, Proposal CL -> Reservation CL ----
    public static final String RT_NON_GOV = 'LES_Non_Government_Commercial_Leasing';
    public static final String FROM_STAGE = 'Proposal CL';
    public static final String TO_STAGE = 'Reservation CL';
    public static final String BYPASS_PERMISSION = 'LES_Bypass_Lease_Agreement_Gate';

    public static void validateProposalToReservation(List<Opportunity> newOpps, Map<Id, Opportunity> oldMap) {
        if (LES_Config_Switch__c.getOrgDefaults().LES_Validation_Rules_Off__c == true
            || FeatureManagement.checkPermission(BYPASS_PERMISSION)) {
            return;
        }
        applyGate(newOpps, oldMap);
    }

    // Gate rules without the switch / bypass check, so tests exercise it whoever runs them.
    @TestVisible
    private static void applyGate(List<Opportunity> newOpps, Map<Id, Opportunity> oldMap) {
        Map<Id, Schema.RecordTypeInfo> rtById = Schema.SObjectType.Opportunity.getRecordTypeInfosById();
        List<Opportunity> gated = new List<Opportunity>();
        Set<Id> quoteIds = new Set<Id>();
        for (Opportunity o : newOpps) {
            Opportunity old = oldMap.get(o.Id);
            Schema.RecordTypeInfo rt = rtById.get(o.RecordTypeId);
            if (old != null && rt != null && rt.getDeveloperName() == RT_NON_GOV
                && o.StageName == TO_STAGE && old.StageName == FROM_STAGE) {
                gated.add(o);
                if (o.SyncedQuoteId != null) {
                    quoteIds.add(o.SyncedQuoteId);
                }
            }
        }
        if (gated.isEmpty()) {
            return;
        }
        Map<Id, Quote> quotes = new Map<Id, Quote>();
        if (!quoteIds.isEmpty()) {
            quotes = new Map<Id, Quote>([
                SELECT Id, Status, LineItemCount, LES_Valid_For_Days__c, LES_Valid_To__c, LES_Validity_Status__c
                FROM Quote WHERE Id IN :quoteIds
                WITH SYSTEM_MODE
            ]);
        }
        for (Opportunity o : gated) {
            List<String> missing = missingItems(quotes.get(o.SyncedQuoteId));
            if (!missing.isEmpty()) {
                o.addError(String.format(System.Label.LES_Reservation_Gate_Error, new List<String>{ String.join(missing, '; ') }));
            }
        }
    }

    @TestVisible
    private static List<String> missingItems(Quote q) {
        List<String> missing = new List<String>();
        if (q == null) {
            missing.add('no primary (synced) Quote');
            return missing;
        }
        if (q.LineItemCount == null || q.LineItemCount < 1) {
            missing.add('at least one unit on the Quote');
        }
        if (q.LES_Valid_For_Days__c == null || q.LES_Valid_To__c == null) {
            missing.add('proposal validity dates (Valid For (Days) / Valid To)');
        }
        if (String.isBlank(q.LES_Validity_Status__c)) {
            missing.add('proposal validity status');
        }
        if (q.Status != 'Approved') {
            missing.add('Quote status must be Approved (currently ' + (q.Status == null ? 'blank' : q.Status) + ')');
        }
        return missing;
    }
}