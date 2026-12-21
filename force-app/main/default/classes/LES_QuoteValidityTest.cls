@IsTest
private class LES_QuoteValidityTest {
    @TestSetup
    static void setup() {
        insert new RES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), RES_Triggers_Off__c = false, RES_Validation_Rules_Off__c = false);
        insert new LES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), LES_Validation_Rules_Off__c = false);
    }

    private static Id rtId(String sobj, String dev) {
        return Schema.getGlobalDescribe().get(sobj).getDescribe().getRecordTypeInfosByDeveloperName().get(dev).getRecordTypeId();
    }

    private static Opportunity makeOpp() {
        Account a = new Account(Name = 'Validity Test Acct');
        insert a;
        Opportunity o = new Opportunity(Name = 'Opp', AccountId = a.Id, CloseDate = Date.today().addDays(30),
            StageName = 'Proposal CL', RecordTypeId = rtId('Opportunity', RES_OpportunityServices.RT_NON_GOV));
        insert o;
        return o;
    }

    @IsTest
    static void validToIsSetOnInsertAndExtendedFromCurrentValidTo() {
        Opportunity o = makeOpp();
        Quote q = new Quote(Name = 'Q', OpportunityId = o.Id, LES_Valid_For_Days__c = 5,
            RecordTypeId = rtId('Quote', RES_OpportunityServices.RT_NON_GOV));
        insert q;
        q = [SELECT LES_Valid_To__c, LES_Validity_Status__c FROM Quote WHERE Id = :q.Id];
        System.assertNotEquals(null, q.LES_Valid_To__c);
        System.assert(q.LES_Valid_To__c > Date.today());
        System.assertEquals('Active', q.LES_Validity_Status__c);
        Date first = q.LES_Valid_To__c;

        q.LES_Valid_For_Days__c = 3;
        update q;
        q = [SELECT LES_Valid_To__c FROM Quote WHERE Id = :q.Id];
        System.assert(q.LES_Valid_To__c > first, 'Extension counts from the current Valid To');
    }

    @IsTest
    static void validForDaysIsMandatoryOnCommercialQuotes() {
        Opportunity o = makeOpp();
        Quote q = new Quote(Name = 'Q', OpportunityId = o.Id,
            RecordTypeId = rtId('Quote', RES_OpportunityServices.RT_NON_GOV));
        try {
            insert q;
            System.assert(false, 'Expected validation failure');
        } catch (DmlException e) {
            System.assert(e.getMessage().contains('Valid For (Days)'));
        }
    }

    @IsTest
    static void gateListsEverythingMissing() {
        Quote empty = new Quote(Status = 'Draft');
        List<String> missing = RES_OpportunityServices.missingItems(empty);
        System.assertEquals(4, missing.size());
        System.assertEquals(1, RES_OpportunityServices.missingItems(null).size());
    }

    @IsTest
    static void gateBlocksProposalToReservationWithoutApprovedQuote() {
        Id rt = rtId('Opportunity', RES_OpportunityServices.RT_NON_GOV);
        Id oppId = Opportunity.SObjectType.getDescribe().getKeyPrefix() + '000000000001';
        Opportunity oldOpp = new Opportunity(Id = oppId, RecordTypeId = rt, StageName = 'Proposal CL');
        Opportunity newOpp = new Opportunity(Id = oppId, RecordTypeId = rt, StageName = 'Reservation CL');
        User u = new User(Alias = 'gate', Email = 'gate@example.com', Username = 'gate' + System.currentTimeMillis() + '@example.com',
            LastName = 'Gate', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'Asia/Riyadh', ProfileId = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1].Id);
        System.runAs(u) {
            RES_OpportunityServices.validateProposalToReservation(
                new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ oppId => oldOpp });
        }
        System.assert(newOpp.hasErrors(), 'Expected stage gate error');
        System.assert(newOpp.getErrors()[0].getMessage().contains('Cannot move to Reservation'));
    }
}