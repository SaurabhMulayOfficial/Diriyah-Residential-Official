/**
 * DIR-2069 - Commercial Leasing lead qualification and conversion.
 * Covers conversion of both leasing record types into Account + Contact + Opportunity,
 * optional CR / VAT / Employees, the field mapping and the Opportunity record type alignment.
 */
@IsTest
private class LES_LeadConversionTest {

    private static final String RT_GOV = 'LES_Government_Commercial_Leasing';
    private static final String RT_NON_GOV = 'LES_Non_Government_Commercial_Leasing';

    private static Lead createLead(String rtName, String prefix, Boolean withOptional) {
        return createLead(rtName, prefix, withOptional, null);
    }

    private static Lead createLead(String rtName, String prefix, Boolean withOptional, Id ownerId) {
        Lead l = new Lead(
            FirstName = 'Conv',
            LastName = prefix,
            Company = prefix + ' Company',
            Email = prefix.toLowerCase() + '@lesdir2069test.com',
            RecordTypeId = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(rtName).getRecordTypeId(),
            LES_Required_Space_Range__c = '250–500 sqm',
            LES_Account_Type__c = 'Group',
            LES_Customer_Type__c = 'Local Customer'
        );
        if (ownerId != null) {
            l.OwnerId = ownerId;
        }
        if (withOptional) {
            l.NumberOfEmployees = 120;
            String unique = String.valueOf(Math.abs(Crypto.getRandomLong()));
            l.RES_CR_Number__c = unique.leftPad(10, '7').left(10);
            l.RES_VAT_Registration_Number__c = '3' + unique.leftPad(13, '7').left(13) + '3';
        }
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        Database.SaveResult r = Database.insert(l, opts);
        System.assert(r.isSuccess(), String.valueOf(r.getErrors()));
        return l;
    }

    // Mirrors the popup: first attempt is intercepted, then Proceed saves Status 04 and queues the conversion.
    private static void qualify(Lead l) {
        l.RES_Lead_Sub_Status__c = 'Qualified';
        update l;
        Lead interim = [SELECT RES_Pending_Qualified_Review__c FROM Lead WHERE Id = :l.Id];
        System.assertEquals(true, interim.RES_Pending_Qualified_Review__c, 'Confirmation is required first');
        System.assertEquals('01', [SELECT Status FROM Lead WHERE Id = :l.Id].Status, 'Status does not move before confirmation');
        l.Status = '04';
        l.RES_Lead_Sub_Status__c = 'Qualified';
        l.RES_Pending_Qualified_Review__c = false;
        update l;
        RES_LeadConversionHandler.triggerLeadConversion(l.Id);
    }

    private static void assertConverted(Id leadId, String expectedOppRt) {
        Lead c = [SELECT Status, IsConverted, ConvertedAccountId, ConvertedContactId, ConvertedOpportunityId FROM Lead WHERE Id = :leadId];
        System.assertEquals(true, c.IsConverted, 'Lead must be converted');
        System.assertEquals('Converted', c.Status);
        System.assertNotEquals(null, c.ConvertedAccountId);
        System.assertNotEquals(null, c.ConvertedContactId);
        System.assertNotEquals(null, c.ConvertedOpportunityId);
        Opportunity o = [SELECT RecordType.DeveloperName, StageName FROM Opportunity WHERE Id = :c.ConvertedOpportunityId];
        System.assertEquals(expectedOppRt, o.RecordType.DeveloperName, 'Opportunity record type follows the Lead');
        System.assertEquals('Options CL', o.StageName, 'Leasing Opportunity starts at Options CL');
    }

    @IsTest
    static void governmentLeadConvertsWithoutRfpOrOptionalFields() {
        Lead l = createLead(RT_GOV, 'GovConv', false);
        Test.startTest();
        qualify(l);
        Test.stopTest();
        assertConverted(l.Id, RT_GOV);
        Account a = [SELECT LES_Government_Account__c, LES_Commercial_Leasing_Account__c FROM Account
                     WHERE Id IN (SELECT ConvertedAccountId FROM Lead WHERE Id = :l.Id)];
        System.assertEquals(true, a.LES_Government_Account__c, 'Government lead marks the Account as a Government Account');
        System.assertEquals(true, a.LES_Commercial_Leasing_Account__c);
    }

    @IsTest
    static void nonGovernmentLeadConvertsAndMapsFields() {
        Lead l = createLead(RT_NON_GOV, 'NgConv', true);
        Test.startTest();
        qualify(l);
        Test.stopTest();
        assertConverted(l.Id, RT_NON_GOV);
        Lead c = [SELECT ConvertedAccountId FROM Lead WHERE Id = :l.Id];
        Account a = [SELECT NumberOfEmployees, LES_Account_Type__c, LES_Customer_Type__c, LES_Commercial_Leasing_Account__c
                     FROM Account WHERE Id = :c.ConvertedAccountId];
        System.assertEquals(120, a.NumberOfEmployees);
        System.assertEquals('Group', a.LES_Account_Type__c);
        System.assertEquals('Local Customer', a.LES_Customer_Type__c);
        System.assertEquals(true, a.LES_Commercial_Leasing_Account__c, 'Account is flagged as a Commercial Leasing account');
        System.assertEquals(false, [SELECT LES_Government_Account__c FROM Account WHERE Id = :c.ConvertedAccountId].LES_Government_Account__c,
            'Non-Government lead does not mark the Account as Government');
    }

    @IsTest
    static void leasingLeadsDoNotWaitForSla() {
        Lead l = createLead(RT_NON_GOV, 'NoSla', false);
        System.assertEquals(null, [SELECT RES_SLA_Status__c FROM Lead WHERE Id = :l.Id].RES_SLA_Status__c);
        Test.startTest();
        qualify(l);
        Test.stopTest();
        System.assertEquals(true, [SELECT IsConverted FROM Lead WHERE Id = :l.Id].IsConverted);
    }

    // A leasing user's default Opportunity record type is Non-Government, so the Opportunity is inserted with it,
    // the before-insert flow sets Stage = Options, and the record type is then aligned to the Lead (Government).
    @IsTest
    static void leasingProfileUserGetsOptionsStageAndMatchingRecordType() {
        List<Profile> profiles = [SELECT Id FROM Profile WHERE Name = 'Diriyah Commercial Leasing Standard Profile' LIMIT 1];
        System.assert(!profiles.isEmpty(), 'Leasing profile not found');
        String uniq = String.valueOf(Math.abs(Crypto.getRandomLong()));
        User u = new User(
            Alias = 'lesconv', Email = 'lesconv' + uniq + '@lesdir2069test.com', Username = 'lesconv' + uniq + '@lesdir2069test.com',
            LastName = 'LesConv', ProfileId = profiles[0].Id, TimeZoneSidKey = 'Asia/Riyadh', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        // runAs separates this setup DML from the Lead inserts below (mixed DML restriction)
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            // Object/field access for leasing users comes from the permission set, not the profile
            List<PermissionSet> ps = [SELECT Id FROM PermissionSet WHERE Name = 'LES_Diriyah_Commercial_Leasing_Team_Member' LIMIT 1];
            System.assert(!ps.isEmpty(), 'Leasing permission set not found');
            insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps[0].Id);
        }

        Lead govLead = createLead(RT_GOV, 'ProfGov', false, u.Id);
        Lead nonGovLead = createLead(RT_NON_GOV, 'ProfNon', false, u.Id);
        System.runAs(u) {
            Test.startTest();
            qualify(govLead);
            qualify(nonGovLead);
            Test.stopTest();
        }
        for (Lead l : new List<Lead>{ govLead, nonGovLead }) {
            String rtName = l.Id == govLead.Id ? RT_GOV : RT_NON_GOV;
            assertConverted(l.Id, rtName);
            Lead c = [SELECT ConvertedOpportunityId FROM Lead WHERE Id = :l.Id];
            System.assertEquals('Options CL', [SELECT StageName FROM Opportunity WHERE Id = :c.ConvertedOpportunityId].StageName,
                'Leasing Opportunity starts at Options for ' + rtName);
        }
    }
}
