public without sharing class RES_OpportunityTriggerHandler extends RES_BaseTriggerHandler {
    public RES_OpportunityTriggerHandler() {}

    protected override void beforeInsert() {
        RES_OpportunityServices.flagConversionOpportunities((List<Opportunity>) Trigger.new);
    }
    protected override void beforeUpdate() {
        RES_OpportunityServices.validateProposalToReservation((List<Opportunity>) Trigger.new, (Map<Id, Opportunity>) Trigger.oldMap);
    }

    protected override void afterInsert() {
    
    }

    protected override void afterUpdate() {
        RES_OpportunityServices.applySoftHoldOnProducts((List<Opportunity>) Trigger.new, (Map<Id, Opportunity>) Trigger.OldMap);
    }
}