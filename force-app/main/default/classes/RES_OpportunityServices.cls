/**
 * Opportunity trigger services: soft hold on Reservation and the conversion flag that exempts lead-conversion Opportunities from the record type check (DIR-2485).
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

    // Developer name of the Non-Government Commercial Leasing record type (also used by the leasing tests).
    public static final String RT_NON_GOV = 'LES_Non_Government_Commercial_Leasing';
}
