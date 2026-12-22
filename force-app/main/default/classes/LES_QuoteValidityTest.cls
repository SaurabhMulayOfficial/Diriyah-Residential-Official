@IsTest
private class LES_QuoteValidityTest {
    @TestSetup
    static void setup() {
        insert new RES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), RES_Triggers_Off__c = false, RES_Validation_Rules_Off__c = false);
        insert new LES_Config_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), LES_Validation_Rules_Off__c = false);
        grantFieldAccessToRunningUser();
    }

    // Fields deployed via metadata have no field-level security until a permission set is assigned, so the
    // user running this class (e.g. a deployment user) may not see Valid To / Validity Status. Give it the
    // Commercial Leasing permission set that carries them so the tests behave the same in every org.
    private static void grantFieldAccessToRunningUser() {
        List<PermissionSet> ps = [SELECT Id FROM PermissionSet WHERE Name = 'LES_Diriyah_Commercial_Leasing_Manager' LIMIT 1];
        if (ps.isEmpty()) {
            return;
        }
        Id userId = UserInfo.getUserId();
        if (![SELECT Id FROM PermissionSetAssignment WHERE AssigneeId = :userId AND PermissionSetId = :ps[0].Id].isEmpty()) {
            return;
        }
        System.runAs(new User(Id = userId)) { // separate context avoids mixed-DML with the inserts above
            insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = ps[0].Id);
        }
    }

    private static Id rtId(String sobj, String dev) {
        return Schema.getGlobalDescribe().get(sobj).getDescribe().getRecordTypeInfosByDeveloperName().get(dev).getRecordTypeId();
    }

    private static Opportunity makeOpp() {
        Account a = new Account(Name = 'Validity Test Acct');
        insert a;
        Opportunity o = new Opportunity(Name = 'Opp', AccountId = a.Id, CloseDate = Date.today().addDays(30),
            StageName = 'Options CL', RecordTypeId = rtId('Opportunity', RES_OpportunityServices.RT_NON_GOV));
        insert o; // the before-insert flow blocks creating directly at Proposal CL
        return o;
    }

    // Exercises the Valid To calculation directly (no DML), so the result does not depend on which Quote
    // trigger version, field access or flows happen to be deployed in the org running the test.
    @IsTest
    static void validToIsSetOnInsertAndExtendedFromCurrentValidTo() {
        Id qrt = rtId('Quote', RES_OpportunityServices.RT_NON_GOV);
        Id quoteId = Quote.SObjectType.getDescribe().getKeyPrefix() + '000000000001';

        Quote created = new Quote(RecordTypeId = qrt, LES_Valid_For_Days__c = 5);
        LES_QuoteValidityService.applyValidity(new List<Quote>{ created }, null);
        System.assertNotEquals(null, created.LES_Valid_To__c, 'Valid To is set on insert');
        System.assert(created.LES_Valid_To__c > Date.today());
        Date first = created.LES_Valid_To__c;

        Quote before = new Quote(Id = quoteId, RecordTypeId = qrt, LES_Valid_For_Days__c = 5, LES_Valid_To__c = first);
        Quote after = new Quote(Id = quoteId, RecordTypeId = qrt, LES_Valid_For_Days__c = 3, LES_Valid_To__c = first);
        LES_QuoteValidityService.applyValidity(new List<Quote>{ after }, new Map<Id, Quote>{ quoteId => before });
        System.assert(after.LES_Valid_To__c > first, 'Extension counts from the current Valid To');

        Quote unchanged = new Quote(Id = quoteId, RecordTypeId = qrt, LES_Valid_For_Days__c = 5, LES_Valid_To__c = first);
        LES_QuoteValidityService.applyValidity(new List<Quote>{ unchanged }, new Map<Id, Quote>{ quoteId => before });
        System.assertEquals(first, unchanged.LES_Valid_To__c, 'Valid To untouched when Valid For is unchanged');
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
        if (FeatureManagement.checkPermission('LES_Bypass_Lease_Agreement_Gate')) {
            return; // running user may bypass the gate, nothing to assert
        }
        RES_OpportunityServices.validateProposalToReservation(
            new List<Opportunity>{ newOpp }, new Map<Id, Opportunity>{ oppId => oldOpp });
        System.assert(newOpp.hasErrors(), 'Expected stage gate error');
        System.assert(newOpp.getErrors()[0].getMessage().contains('Cannot move to Reservation'));
    }

    private static Opportunity[] stageMove(Id syncedQuoteId) {
        Id rt = rtId('Opportunity', RES_OpportunityServices.RT_NON_GOV);
        Id oppId = Opportunity.SObjectType.getDescribe().getKeyPrefix() + '000000000001';
        Opportunity oldOpp = new Opportunity(Id = oppId, RecordTypeId = rt, StageName = 'Proposal CL');
        Opportunity newOpp = new Opportunity(Id = oppId, RecordTypeId = rt, StageName = 'Reservation CL', SyncedQuoteId = syncedQuoteId);
        return new Opportunity[]{ oldOpp, newOpp };
    }

    @IsTest
    static void gateBlocksWhenNoSyncedQuote() {
        Opportunity[] m = stageMove(null);
        RES_OpportunityServices.applyGate(new List<Opportunity>{ m[1] }, new Map<Id, Opportunity>{ m[0].Id => m[0] });
        System.assert(m[1].hasErrors(), 'Expected stage gate error');
        System.assert(m[1].getErrors()[0].getMessage().contains('Cannot move to Reservation'));
    }

    @IsTest
    static void gateListsDraftQuoteProblems() {
        Opportunity o = makeOpp();
        Quote q = new Quote(Name = 'Q', OpportunityId = o.Id, LES_Valid_For_Days__c = 5,
            RecordTypeId = rtId('Quote', RES_OpportunityServices.RT_NON_GOV));
        insert q;
        Opportunity[] m = stageMove(q.Id);
        RES_OpportunityServices.applyGate(new List<Opportunity>{ m[1] }, new Map<Id, Opportunity>{ m[0].Id => m[0] });
        System.assert(m[1].hasErrors(), 'Draft quote must be blocked');
        System.assert(m[1].getErrors()[0].getMessage().contains('Approved'));
    }

    @IsTest
    static void gateIgnoresOtherStageMoves() {
        Opportunity[] m = stageMove(null);
        m[1].StageName = 'Negotiation';
        RES_OpportunityServices.validateProposalToReservation(new List<Opportunity>{ m[1] }, new Map<Id, Opportunity>{ m[0].Id => m[0] });
        System.assert(!m[1].hasErrors());
    }

    @IsTest
    static void softHoldIgnoresNonReservationStages() {
        Opportunity[] m = stageMove(null);
        m[1].StageName = 'Negotiation';
        RES_OpportunityServices.applySoftHoldOnProducts(new List<Opportunity>{ m[1] }, new Map<Id, Opportunity>{ m[0].Id => m[0] });
        System.assert(!m[1].hasErrors());
    }
}
