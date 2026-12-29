/**
 * DIR-2588 - a lead is converted into the existing Account it matched even when sharing hides that Account from the
 * converting user (a Residential specialist converting a lead that matches a Commercial Leasing Account).
 */
@IsTest
private class RES_LeadConvertExecutorTest {

    private static final String PROJECT = 'Amansamar Residences Wadi Safar';

    private static User createSpecialist() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Diriyah Residential Sales Standard Profile' LIMIT 1];
        String uniq = String.valueOf(Math.abs(Crypto.getRandomLong())).left(10);
        User u = new User(
            Alias = 'resspec', Email = 'resspec' + uniq + '@dir2588test.com', Username = 'resspec' + uniq + '@dir2588test.com',
            LastName = 'ResSpecialist', ProfileId = p.Id, TimeZoneSidKey = 'Asia/Riyadh', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            insert new PermissionSetAssignment(AssigneeId = u.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'RES_Diriyah_Residential_Sales_Relationship_Manager_Permission_Set' LIMIT 1].Id);
        }
        return u;
    }

    private static Database.LeadConvert buildConvert(Id leadId, String status, Id accountId) {
        Database.LeadConvert lc = new Database.LeadConvert();
        lc.setLeadId(leadId);
        lc.setConvertedStatus(status);
        if (accountId != null) {
            lc.setAccountId(accountId);
        }
        return lc;
    }

    @IsTest
    static void leadIsConvertedIntoAnAccountTheUserCannotSee() {
        String status = new RES_LeadDAOLayer().getConvertedStatusLabel('Converted');
        User specialist = createSpecialist();
        Account hidden = RES_TestDataFactory.createAccountWithName('Hidden Leasing Account');
        Lead lead = RES_TestDataFactory.createLeadWithProject('dir2588@test.com', PROJECT);
        update new Lead(Id = lead.Id, OwnerId = specialist.Id);

        List<Database.LeadConvertResult> results;
        Boolean userCanSee;
        System.runAs(specialist) {
            userCanSee = [SELECT RecordId, HasReadAccess FROM UserRecordAccess WHERE UserId = :specialist.Id AND RecordId = :hidden.Id].HasReadAccess;
            Test.startTest();
            results = RES_LeadConvertExecutor.convert(new List<Database.LeadConvert>{ buildConvert(lead.Id, status, hidden.Id) });
            Test.stopTest();
        }

        System.assertEquals(1, results.size());
        System.assert(results[0].isSuccess(), 'The lead converts into the existing Account: ' + results[0].getErrors());
        System.assertEquals(hidden.Id, results[0].getAccountId(), 'The existing Account is tagged, not a new one (visible to the user: ' + userCanSee + ')');
        System.assertEquals(hidden.Id, [SELECT ConvertedAccountId FROM Lead WHERE Id = :lead.Id].ConvertedAccountId);
    }

    @IsTest
    static void resultsKeepTheOrderOfTheInput() {
        String status = new RES_LeadDAOLayer().getConvertedStatusLabel('Converted');
        Account existing = RES_TestDataFactory.createAccountWithName('Order Test Account');
        Lead withTarget = RES_TestDataFactory.createLeadWithProject('order1@test.com', PROJECT);
        Lead withoutTarget = RES_TestDataFactory.createLeadWithProject('order2@test.com', PROJECT);

        List<Database.LeadConvertResult> results = RES_LeadConvertExecutor.convert(new List<Database.LeadConvert>{
            buildConvert(withoutTarget.Id, status, null),
            buildConvert(withTarget.Id, status, existing.Id)
        });

        System.assertEquals(2, results.size());
        System.assertEquals(withoutTarget.Id, results[0].getLeadId(), 'First result belongs to the first lead');
        System.assertEquals(withTarget.Id, results[1].getLeadId(), 'Second result belongs to the second lead');
        System.assertEquals(existing.Id, results[1].getAccountId());
    }

    @IsTest
    static void matchedAccountTheUserCannotSeeStaysTheConversionTarget() {
        // UAT "Test Copperline": the duplicate search found the Commercial Leasing Account, but resolving its type through
        // a with-sharing DAO dropped it because the specialist cannot read it. It must stay the target.
        User specialist = createSpecialist();
        Account hidden = RES_TestDataFactory.createAccountWithName('Hidden Leasing Account Target');
        Lead lead = RES_TestDataFactory.createLeadWithProject('dir2588target@test.com', PROJECT);
        update new Lead(Id = lead.Id, OwnerId = specialist.Id);
        lead = [SELECT Id, MobilePhone, RecordTypeId, OwnerId FROM Lead WHERE Id = :lead.Id];

        Map<Id, RES_LeadConversionHandler.ConversionTarget> targets;
        System.runAs(specialist) {
            Map<Id, List<SObject>> duplicates = new Map<Id, List<SObject>>{ lead.Id => new List<SObject>{ hidden } };
            targets = RES_LeadConversionHandler.resolveConversionTargets(new List<Lead>{ lead }, duplicates, new Map<String, Id>());
        }

        System.assertEquals(hidden.Id, targets.get(lead.Id).accountId, 'The matched Account is kept although the user cannot read it');
    }

    @IsTest
    static void duplicateFinderRunsTheDuplicateRules() {
        // The result depends on the org's duplicate rules, so only that the call works is asserted here
        List<Datacloud.FindDuplicatesResult> results = RES_DuplicateFinder.find(new List<SObject>{
            new Account(Name = 'Finder Probe Account ' + String.valueOf(Math.abs(Crypto.getRandomLong())).left(8))
        });
        System.assertEquals(1, results.size());
        System.assert(results[0].isSuccess());
    }

    @IsTest
    static void emptyInputGivesEmptyResult() {
        System.assert(RES_LeadConvertExecutor.convert(null).isEmpty());
        System.assert(RES_LeadConvertExecutor.convert(new List<Database.LeadConvert>()).isEmpty());
    }
}
