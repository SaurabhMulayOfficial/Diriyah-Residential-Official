/**
 * This is Lead Trigger Handler class. Call your service/Utility class methods from here. And implement the logic in those classes.
 */

public with sharing class RES_LeadTriggerHandler extends RES_BaseTriggerHandler {

    protected override void beforeInsert() {
        RES_LeadServices.selectLeadRecordType((List<Lead>) newRecords); 
        RES_LeadServices.applyDeduplicationRules((List<Lead>) newRecords, 'Residential Sales');
        RES_LeadServices.runReassignmentRule((List<Lead>) newRecords);
        RES_LeadServices.setUpdateSLATimeOnLead((List<Lead>) newRecords, null, false, null); 
    }

    protected override void afterInsert(){
        RES_LeadServices.updateRoutingRecordResults();
        RES_LeadServices.processDuplicationEmails();
    }

    protected override void beforeUpdate() {
        RES_MobileNumberService.normalizeLeadMobileNumbers((List<Lead>) newRecords, (Map<Id, Lead>) oldRecordMap);
        RES_LeadServices.setUpdateSLATimeOnLead((List<Lead>) newRecords, (Map<Id, Lead>) oldRecordMap,false, null);
        RES_LeadServices.manageLeadRoutingRecords((List<Lead>) newRecords, (Map<Id, Lead>) oldRecordMap);
    }

    protected override void afterUpdate() {
        RES_LeadServices.convertQualifiedLeads((List<Lead>) newRecords, (Map<Id, Lead>) oldRecordMap);
    }

    protected override void afterUpdate() {
        RES_LeadServices.convertQualifiedLeads((list<lead>)Trigger.new, (Map<id, lead>)Trigger.oldMap);
    }
    
}