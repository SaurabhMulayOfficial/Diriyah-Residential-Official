/**
 * Coverage for RES_OpportunityServices: conversion flag (DIR-2485), Proposal -> Reservation gate and soft-hold filter.
 */
@IsTest
private class RES_OpportunityServicesTest {

    private static Id fakeOppId() {
        return Id.valueOf(Opportunity.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
    }

    private static Id nonGovRtId() {
        return Schema.SObjectType.Opportunity.getRecordTypeInfosByDeveloperName().get(RES_OpportunityServices.RT_NON_GOV).getRecordTypeId();
    }

    private static void setValidationSwitch(Boolean off) {
        insert new LES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), LES_Validation_Rules_Off__c = off);
    }

    private static Opportunity gatedOpp(String stage) {
        return new Opportunity(Id = fakeOppId(), Name = 'Gate', RecordTypeId = nonGovRtId(), StageName = stage, CloseDate = Date.today().addDays(30));
    }

    @IsTest
    static void conversionOpportunitiesAreFlaggedOnlyWhileConverting() {
        Opportunity o = new Opportunity(Name = 'Manual', StageName = 'Options CL', CloseDate = Date.today().addDays(30));
        RES_OpportunityServices.flagConversionOpportunities(new List<Opportunity>{ o });
        System.assertNotEquals(true, o.LES_Skip_RT_Check__c, 'Outside conversion the record type check still applies');
        LES_LeadConversionService.isConverting = true;
        RES_OpportunityServices.flagConversionOpportunities(new List<Opportunity>{ o });
        LES_LeadConversionService.isConverting = false;
        System.assertEquals(true, o.LES_Skip_RT_Check__c, 'Conversion-created Opportunity skips the record type check');
    }

    @IsTest
    static void gateBlocksReservationWithoutPrimaryQuote() {
        setValidationSwitch(false);
        Opportunity oldOpp = gatedOpp(RES_OpportunityServices.FROM_STAGE);
        Opportunity newOpp = gatedOpp(RES_OpportunityServices.TO_STAGE);
        RES_OpportunityServices.validateProposalToReservation(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ oldOpp.Id => oldOpp });
        System.assert(newOpp.hasErrors(), 'No synced Quote blocks the move to Reservation');
        System.assert(newOpp.getErrors()[0].getMessage().contains('no primary (synced) Quote'));
    }

    @IsTest
    static void gateIgnoresOtherStageChangesAndRecordTypes() {
        setValidationSwitch(false);
        Opportunity oldOpp = gatedOpp(RES_OpportunityServices.FROM_STAGE);
        Opportunity otherStage = gatedOpp('Options CL');
        RES_OpportunityServices.validateProposalToReservation(
            new List<Opportunity>{ otherStage }, new Map<Id, Opportunity>{ oldOpp.Id => oldOpp });
        System.assert(!otherStage.hasErrors(), 'Only Proposal CL -> Reservation CL is gated');
    }

    @IsTest
    static void gateIsSkippedWhenValidationRulesAreOff() {
        setValidationSwitch(true);
        Opportunity oldOpp = gatedOpp(RES_OpportunityServices.FROM_STAGE);
        Opportunity newOpp = gatedOpp(RES_OpportunityServices.TO_STAGE);
        RES_OpportunityServices.validateProposalToReservation(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ oldOpp.Id => oldOpp });
        System.assert(!newOpp.hasErrors(), 'Config switch bypasses the gate');
    }

    @IsTest
    static void missingItemsListsEveryGap() {
        System.assertEquals(1, RES_OpportunityServices.missingItems(null).size());
        Quote q = new Quote(Name = 'Q', Status = 'Draft');
        List<String> missing = RES_OpportunityServices.missingItems(q);
        System.assertEquals(4, missing.size(), 'units, validity dates, validity status and approval are all missing');
        q.LES_Valid_For_Days__c = 10;
        q.LES_Valid_To__c = Date.today().addDays(10);
        q.Status = null;
        System.assertEquals(3, RES_OpportunityServices.missingItems(q).size());
        q.Status = 'Approved';
        System.assert(!RES_OpportunityServices.missingItems(q).isEmpty(), 'Units and validity status are still missing');
    }

    @IsTest
    static void softHoldOnlyAppliesWhenMovingToReservation() {
        Opportunity oldOpp = gatedOpp('Options CL');
        Opportunity newOpp = gatedOpp('Options CL');
        RES_OpportunityServices.applySoftHoldOnProducts(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ oldOpp.Id => oldOpp });
        System.assert(!newOpp.hasErrors(), 'No stage change means no soft hold is attempted');
    }
}
