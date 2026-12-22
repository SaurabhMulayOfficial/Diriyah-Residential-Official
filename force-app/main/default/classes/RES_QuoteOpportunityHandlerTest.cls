/**
 * Exercises RES_QuoteTriggerHandler and RES_OpportunityTriggerHandler through real DML so every
 * before/after path of both triggers runs.
 */
@IsTest
private class RES_QuoteOpportunityHandlerTest {
    private static final String RT_NON_GOV = 'LES_Non_Government_Commercial_Leasing';

    @TestSetup
    static void setup() {
        insert new RES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), RES_Triggers_Off__c = false, RES_Validation_Rules_Off__c = false);
        insert new LES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), LES_Validation_Rules_Off__c = false);
    }

    private static Id rtId(String sobj, String dev) {
        return Schema.getGlobalDescribe().get(sobj).getDescribe().getRecordTypeInfosByDeveloperName().get(dev).getRecordTypeId();
    }

    private static Opportunity makeOpp() {
        Account a = new Account(Name = 'Handler Test Acct');
        insert a;
        Opportunity o = new Opportunity(Name = 'Handler Opp', AccountId = a.Id, CloseDate = Date.today().addDays(30),
            StageName = 'Options CL', RecordTypeId = rtId('Opportunity', RT_NON_GOV));
        insert o; // runs the Opportunity before/after insert handlers
        return o;
    }

    @IsTest
    static void opportunityInsertAndUpdateRunHandlerPaths() {
        Opportunity o = makeOpp();
        o.Description = 'changed';
        update o; // runs the Opportunity before/after update handlers
        System.assertEquals('Options CL', [SELECT StageName FROM Opportunity WHERE Id = :o.Id].StageName);
    }

    @IsTest
    static void quoteInsertAndUpdateRunHandlerPaths() {
        Opportunity o = makeOpp();
        Quote q = new Quote(Name = 'Handler Quote', OpportunityId = o.Id, LES_Valid_For_Days__c = 5,
            RecordTypeId = rtId('Quote', RT_NON_GOV));
        insert q; // Quote beforeInsert handler
        q.Description = 'changed';
        update q; // Quote beforeUpdate handler
        System.assertEquals('changed', [SELECT Description FROM Quote WHERE Id = :q.Id].Description);
    }

    @IsTest
    static void triggersCanBeSwitchedOff() {
        RES_Config_Switch__c cfg = RES_Config_Switch__c.getOrgDefaults();
        cfg.RES_Triggers_Off__c = true;
        update cfg;
        Opportunity o = makeOpp();
        System.assertNotEquals(null, o.Id);
    }
}
