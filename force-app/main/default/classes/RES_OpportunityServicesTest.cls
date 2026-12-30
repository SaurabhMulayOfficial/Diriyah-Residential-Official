/**
 * Coverage for RES_OpportunityServices (conversion flag DIR-2485, soft-hold filter) and the Commercial Leasing
 * Opportunity stage transition validation rules.
 */
@IsTest
private class RES_OpportunityServicesTest {

    @TestSetup
    static void setup() {
        insert new LES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), LES_Validation_Rules_Off__c = false);
    }

    private static Id rtId(String sobj, String dev) {
        return Schema.getGlobalDescribe().get(sobj).getDescribe().getRecordTypeInfosByDeveloperName().get(dev).getRecordTypeId();
    }

    private static Id fakeOppId() {
        return Id.valueOf(Opportunity.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
    }

    private static Opportunity stagedOpp(String stage) {
        return new Opportunity(Id = fakeOppId(), Name = 'Gate', StageName = stage, CloseDate = Date.today().addDays(30));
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
    static void softHoldOnlyAppliesWhenMovingToReservation() {
        Opportunity oldOpp = stagedOpp('Options CL');
        Opportunity newOpp = stagedOpp('Options CL');
        RES_OpportunityServices.applySoftHoldOnProducts(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ oldOpp.Id => oldOpp });
        System.assert(!newOpp.hasErrors(), 'No stage change means no soft hold is attempted');
    }

    // ---- Stage transition validation rules (Non-Government Commercial Leasing only) ----
    // LES_NonGov_Opt_To_Prop_Prereq and LES_NonGov_Prop_To_Resv_Prereq, including the
    // LES_Validation_Rules_Off__c switch and the LES_Bypass_Stage_Validations custom permission.
    private static final String LES_RT_GOV = 'LES_Government_Commercial_Leasing';
    private static final String RULE_MESSAGE = 'Please complete the pre-requisite mentioned in the guidance before moving to the next step.';

    private static void setRulesOff(Boolean off) {
        LES_Config_Switch__c cs = LES_Config_Switch__c.getOrgDefaults();
        cs.LES_Validation_Rules_Off__c = off;
        upsert cs;
    }

    private static Opportunity makeStageOpp(String rtDevName) {
        Account a = new Account(Name = 'Stage Rule Acct ' + rtDevName, LES_Government_Account__c = (rtDevName == LES_RT_GOV));
        insert a;
        Id rt = rtId('Opportunity', rtDevName);
        Opportunity o = new Opportunity(Name = 'Stage Rule Opp', AccountId = a.Id, CloseDate = Date.today().addDays(30),
            StageName = 'Options CL', RecordTypeId = rt);
        insert o; // the before-insert flow only allows creating at Options CL
        return o;
    }

    private static String updateStage(Opportunity o, String stage) {
        o.StageName = stage;
        Database.SaveResult sr = Database.update(o, false);
        return sr.isSuccess() ? null : sr.getErrors()[0].getMessage();
    }

    private static void assertBlocked(String msg, String context) {
        System.assertNotEquals(null, msg, context + ': expected the validation rule to block the stage change');
        System.assert(msg.contains(RULE_MESSAGE), context + ': unexpected error: ' + msg);
    }

    @IsTest
    static void optionsToProposalBlockedWithoutSyncedQuote_nonGovernment() {
        Opportunity o = makeStageOpp(RES_OpportunityServices.RT_NON_GOV);
        assertBlocked(updateStage(o, 'Proposal CL'), 'Non-Government Options CL -> Proposal CL');
    }

    @IsTest
    static void governmentOpportunityIsNotGated() {
        Opportunity o = makeStageOpp(LES_RT_GOV);
        System.assertEquals(null, updateStage(o, 'Proposal CL'), 'The stage rules apply to Non-Government opportunities only');
    }

    @IsTest
    static void optionsToProposalAllowedWhenRulesAreOff() {
        setRulesOff(true);
        Opportunity o = makeStageOpp(RES_OpportunityServices.RT_NON_GOV);
        System.assertEquals(null, updateStage(o, 'Proposal CL'), 'Config switch skips the rule');
    }

    @IsTest
    static void proposalToReservationBlockedWithoutApprovedQuote() {
        setRulesOff(true);
        Opportunity o = makeStageOpp(RES_OpportunityServices.RT_NON_GOV);
        System.assertEquals(null, updateStage(o, 'Proposal CL'), 'Setup: reach Proposal CL with the switch off');
        setRulesOff(false);
        assertBlocked(updateStage(o, 'Reservation CL'), 'Proposal CL -> Reservation CL');
    }

    @IsTest
    static void optionsToReservationSkippingProposalIsBlocked() {
        Opportunity o = makeStageOpp(RES_OpportunityServices.RT_NON_GOV);
        assertBlocked(updateStage(o, 'Reservation CL'), 'Non-Government Options CL -> Reservation CL');
    }

    @IsTest
    static void bypassPermissionSkipsBothRules() {
        // A separate admin-profile user holding only the bypass custom permission (via a permission set),
        // so the rule sees the permission from the first statement of its own transaction.
        Id adminProfileId = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id;
        String uniq = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User u = new User(Alias = 'stgbyp', Email = 'stagebypass' + uniq + '@example.com', Username = 'stagebypass' + uniq + '@example.com.test',
            LastName = 'StageBypass', ProfileId = adminProfileId, TimeZoneSidKey = 'GMT', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
        insert u;
        PermissionSet ps = new PermissionSet(Name = 'LES_Stage_Bypass_Test', Label = 'LES Stage Bypass Test');
        insert ps;
        List<CustomPermission> cp = [SELECT Id FROM CustomPermission WHERE DeveloperName = 'LES_Bypass_Stage_Validations' LIMIT 1];
        System.assertEquals(1, cp.size(), 'Custom permission LES_Bypass_Stage_Validations must be deployed');
        insert new SetupEntityAccess(ParentId = ps.Id, SetupEntityId = cp[0].Id);
        insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id);

        System.runAs(u) {
            Opportunity o = makeStageOpp(RES_OpportunityServices.RT_NON_GOV);
            System.assertEquals(null, updateStage(o, 'Proposal CL'), 'Bypass permission skips Options -> Proposal rule');
            System.assertEquals(null, updateStage(o, 'Reservation CL'), 'Bypass permission skips Proposal -> Reservation rule');
            Opportunity skip = makeStageOpp(RES_OpportunityServices.RT_NON_GOV);
            System.assertEquals(null, updateStage(skip, 'Reservation CL'), 'Bypass permission skips Options -> Reservation too');
        }
    }
}
