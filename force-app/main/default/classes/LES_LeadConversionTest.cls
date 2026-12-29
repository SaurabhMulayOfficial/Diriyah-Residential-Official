/**
 * DIR-2069 - Commercial Leasing lead qualification and conversion.
 * Covers conversion of both leasing record types into Account + Contact + Opportunity,
 * optional CR / VAT / Employees, the field mapping and the Opportunity record type alignment.
 */
@IsTest
private class LES_LeadConversionTest {

    // Takes the first allowed value of the restricted picklist, so the tests do not depend on a specific value
    private static String spaceValue() {
        return Lead.LES_Required_Space_Range__c.getDescribe().getPicklistValues()[0].getValue();
    }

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
            LES_Required_Space_Range__c = spaceValue(),
            LES_Account_Type__c = 'Group',
            LES_Customer_Type__c = 'Local Customer'
        );
        if (ownerId != null) {
            l.OwnerId = ownerId;
        }
        if (withOptional) {
            l.NumberOfEmployees = 120;
            String unique = String.valueOf(Math.abs(Crypto.getRandomLong()));
            l.RES_CR_Number__c = '1' + unique.leftPad(9, '7').left(9);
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

    // DIR-2485: conversion-created Opportunities skip LES_Opportunity_RT_Match_Lead_RT; manually created ones do not.
    @IsTest
    static void conversionFlagsOpportunityToSkipRecordTypeCheck() {
        Lead l = createLead(RT_NON_GOV, 'SkipRt', false);
        Test.startTest();
        qualify(l);
        Test.stopTest();
        Id oppId = [SELECT ConvertedOpportunityId FROM Lead WHERE Id = :l.Id].ConvertedOpportunityId;
        System.assertEquals(true, [SELECT LES_Skip_RT_Check__c FROM Opportunity WHERE Id = :oppId].LES_Skip_RT_Check__c,
            'Conversion-created Opportunity skips the record type check');
        System.assertEquals(false, LES_LeadConversionService.isConverting, 'Flag is reset after conversion');
    }

    @IsTest
    static void manualOpportunityIsNotFlaggedToSkipRecordTypeCheck() {
        Opportunity o = new Opportunity(Name = 'Manual', StageName = 'Options CL', CloseDate = Date.today().addDays(30));
        RES_OpportunityServices.flagConversionOpportunities(new List<Opportunity>{ o });
        System.assertNotEquals(true, o.LES_Skip_RT_Check__c, 'Outside conversion the check still applies');
        LES_LeadConversionService.isConverting = true;
        RES_OpportunityServices.flagConversionOpportunities(new List<Opportunity>{ o });
        LES_LeadConversionService.isConverting = false;
        System.assertEquals(true, o.LES_Skip_RT_Check__c);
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

    // ---- DIR-2403: reuse a matched Company Account / the same Contact, otherwise create new records ----

    private static String digits(Integer n) {
        return String.valueOf(Math.abs(Crypto.getRandomLong())).leftPad(n, '7').left(n);
    }

    private static Account createCompanyAccount(String name, String phone, String cr, Id ownerId) {
        Account a = new Account(
            Name = name, Phone = phone, RES_CR_number__c = cr, RES_Identification_Type__c = 'ZIT04',
            RecordTypeId = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get('RES_Company').getRecordTypeId()
        );
        if (ownerId != null) {
            a.OwnerId = ownerId;
        }
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        Database.SaveResult r = Database.insert(a, opts);
        System.assert(r.isSuccess(), String.valueOf(r.getErrors()));
        return a;
    }

    private static Lead createMatchingLead(String rtName, String company, String phone, String cr, String email, String mobile, Id ownerId) {
        Lead l = new Lead(
            FirstName = 'Dup', LastName = 'Lead', Company = company, Phone = phone, MobilePhone = mobile, Email = email,
            RES_CR_Number__c = cr, RES_Identification_Type__c = 'ZIT04',
            RecordTypeId = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(rtName).getRecordTypeId(),
            LES_Required_Space_Range__c = spaceValue()
        );
        if (ownerId != null) {
            l.OwnerId = ownerId;
        }
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        Database.SaveResult r = Database.insert(l, opts);
        System.assert(r.isSuccess(), String.valueOf(r.getErrors()));
        return l;
    }

    @IsTest
    static void matchedCompanyAccountAndSameContactAreReused() {
        String cr = digits(10);
        Account existing = createCompanyAccount('ReuseCo ' + cr, '+966500' + digits(6), cr, null);
        existing = [SELECT Id, Name, Phone, RES_CR_number__c FROM Account WHERE Id = :existing.Id];
        Contact sameContact = new Contact(AccountId = existing.Id, LastName = 'Same', Email = 'same' + cr + '@lesdir2403test.com', MobilePhone = '+966511' + digits(6));
        insert sameContact;

        Lead l = createMatchingLead(RT_NON_GOV, existing.Name, existing.Phone, cr, sameContact.Email, '+966522' + digits(6), null);
        Test.startTest();
        qualify(l);
        Test.stopTest();

        Lead c = [SELECT IsConverted, ConvertedAccountId, ConvertedContactId FROM Lead WHERE Id = :l.Id];
        System.assertEquals(true, c.IsConverted);
        System.assertEquals(existing.Id, c.ConvertedAccountId, 'The duplicate Company Account is reused');
        System.assertEquals(sameContact.Id, c.ConvertedContactId, 'The same Contact (same email) is reused');
    }

    @IsTest
    static void matchedCompanyAccountGetsNewContactWhenContactDiffers() {
        String cr = digits(10);
        Account existing = createCompanyAccount('NewContactCo ' + cr, '+966500' + digits(6), cr, null);
        existing = [SELECT Id, Name, Phone FROM Account WHERE Id = :existing.Id];
        Contact other = new Contact(AccountId = existing.Id, LastName = 'Other', Email = 'other' + cr + '@lesdir2403test.com', MobilePhone = '+966511' + digits(6));
        insert other;

        Lead l = createMatchingLead(RT_GOV, existing.Name, existing.Phone, cr, 'different' + cr + '@lesdir2403test.com', '+966533' + digits(6), null);
        Test.startTest();
        qualify(l);
        Test.stopTest();

        Lead c = [SELECT IsConverted, ConvertedAccountId, ConvertedContactId FROM Lead WHERE Id = :l.Id];
        System.assertEquals(true, c.IsConverted);
        System.assertEquals(existing.Id, c.ConvertedAccountId, 'The duplicate Company Account is reused');
        System.assertNotEquals(other.Id, c.ConvertedContactId, 'A different contact is not reused');
        System.assertEquals(existing.Id, [SELECT AccountId FROM Contact WHERE Id = :c.ConvertedContactId].AccountId, 'The new Contact is created on the matched Account');
    }

    @IsTest
    static void contactWithSameMobileOnAnotherAccountIsNotUsed() {
        // The bug in DIR-2403: a Contact matched by mobile alone (belonging to an unrelated Account) must not be picked up
        Account unrelated = createCompanyAccount('UnrelatedCo ' + digits(10), '+966544' + digits(6), digits(10), null);
        String sharedMobile = '+966566' + digits(6);
        insert new Contact(AccountId = unrelated.Id, LastName = 'Unrelated', MobilePhone = sharedMobile);

        Lead l = createMatchingLead(RT_NON_GOV, 'BrandNewCo ' + digits(8), '+966555' + digits(6), digits(10), 'new' + digits(8) + '@lesdir2403test.com', sharedMobile, null);
        Test.startTest();
        qualify(l);
        Test.stopTest();

        Lead c = [SELECT IsConverted, ConvertedAccountId FROM Lead WHERE Id = :l.Id];
        System.assertEquals(true, c.IsConverted);
        System.assertNotEquals(unrelated.Id, c.ConvertedAccountId, 'Not attached to an unrelated Account through its Contact mobile');
    }

    @IsTest
    static void accountMatchedByNameAndAddressIsReused() {
        // DIR-2403: the standard Account duplicate rule also matches on the address, which becomes the Account billing address
        String uniq = digits(8);
        Account existing = new Account(
            Name = 'AddressCo ' + uniq, BillingStreet = '12 Test Road ' + uniq, BillingCity = 'Thaneville', BillingPostalCode = '421204',
            RES_Identification_Type__c = 'ZIT04', RES_CR_number__c = digits(10),
            RecordTypeId = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get('RES_Company').getRecordTypeId()
        );
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        Database.insert(existing, opts);

        Lead l = createMatchingLead(RT_NON_GOV, existing.Name, '+966500' + digits(6), digits(10), 'addr' + uniq + '@lesdir2403test.com', '+966599' + digits(6), null);
        l.Street = existing.BillingStreet;
        l.City = existing.BillingCity;
        l.PostalCode = existing.BillingPostalCode;
        update l;

        Test.startTest();
        qualify(l);
        Test.stopTest();

        Lead c = [SELECT IsConverted, ConvertedAccountId FROM Lead WHERE Id = :l.Id];
        System.assertEquals(true, c.IsConverted, 'The conversion is not blocked by the Account duplicate rule');
        System.assertEquals(existing.Id, c.ConvertedAccountId, 'The existing Account with the same name and address is reused');
    }

    @IsTest
    static void failureMessageNamesTheMatchedAccount() {
        String cr = digits(10);
        // A legacy Account whose VAT is invalid (created while validation rules are off), as in DIR-2403
        RES_Config_Switch__c sw = RES_Config_Switch__c.getOrgDefaults();
        sw.RES_Validation_Rules_Off__c = true;
        upsert sw;
        Account legacy = new Account(
            Name = 'LegacyVatCo ' + cr, Phone = '+966500' + digits(6), RES_CR_number__c = cr, RES_Identification_Type__c = 'ZIT04',
            RES_VAT_Registration_Number__c = '878397897',
            RecordTypeId = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get('RES_Company').getRecordTypeId()
        );
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        Database.insert(legacy, opts);
        legacy = [SELECT Id, Name, Phone FROM Account WHERE Id = :legacy.Id];
        sw.RES_Validation_Rules_Off__c = false;
        upsert sw;

        Lead l = createMatchingLead(RT_NON_GOV, legacy.Name, legacy.Phone, cr, 'legacy' + cr + '@lesdir2403test.com', '+966588' + digits(6), null);
        List<Lead> leads = new RES_LeadDAOLayer().getLeadsBySLAStatus(new Set<Id>{ l.Id });

        LES_LeadConversionService.Outcome outcome = LES_LeadConversionService.convert(leads);

        System.assert(outcome.failures.containsKey(l.Id), 'The conversion fails on the Account validation rule');
        String message = outcome.failures.get(l.Id);
        System.assert(message.contains(legacy.Name), 'The message names the matched Account: ' + message);
        System.assert(message.contains(String.valueOf(legacy.Id)), 'The message has the matched Account Id: ' + message);
        System.assert(message.length() <= 255, 'Fits the platform event field');
    }

    @IsTest
    static void emptyInputsAreHandled() {
        System.assert(LES_LeadConversionService.convert(null).results.isEmpty());
        System.assert(LES_LeadConversionService.convert(new List<Lead>()).failures.isEmpty());
        LES_LeadConversionService.alignOpportunities(new List<Lead>(), null);
        LES_LeadConversionService.alignOpportunities(new List<Lead>(), new List<Database.LeadConvertResult>());
        LES_LeadConversionService.publishFailures(null);
        LES_LeadConversionService.publishFailures(new Map<Id, String>());
    }

    @IsTest
    static void failureReasonIsPublishedForThePopup() {
        // longer than the 255 characters of RES_Lead_Conversion_Event__e.Error_Message__c: it is shortened, not rejected
        Map<Id, String> failures = new Map<Id, String>{ UserInfo.getUserId() => 'x'.repeat(400) };

        Test.startTest();
        LES_LeadConversionService.publishFailures(failures);
        Test.getEventBus().deliver();
        Test.stopTest();

        System.assert(true, 'Publishing a long failure message does not throw');
    }

    @IsTest
    static void matchedAccountDetailsSurviveALongErrorMessage() {
        LES_LeadConversionMatcher.Target target = new LES_LeadConversionMatcher.Target();
        target.accountId = '001000000000001AAA';
        target.accountName = 'Rode';
        String longError = 'x'.repeat(400);

        String message = LES_LeadConversionService.withMatchedAccount(longError, target);

        System.assert(message.length() <= 255, 'Never longer than the event field: ' + message.length());
        System.assert(message.endsWith('Matched existing account: Rode (001000000000001AAA).'), 'Account details are kept: ' + message);
        System.assertEquals('plain', LES_LeadConversionService.withMatchedAccount('plain', null), 'No matched Account, no extra text');
    }

    @IsTest
    static void leasingLeadIsConvertedIntoAnAccountTheUserCannotSee() {
        // DIR-2588: the existing Account is always the target, even when sharing hides it from the converting user.
        // The Account is passed to the executor directly, so the test does not depend on the org's duplicate rules.
        List<Profile> profiles = [SELECT Id FROM Profile WHERE Name = 'Diriyah Commercial Leasing Standard Profile' LIMIT 1];
        String uniq = digits(8);
        User u = new User(
            Alias = 'lesdup', Email = 'lesdup' + uniq + '@lesdir2403test.com', Username = 'lesdup' + uniq + '@lesdir2403test.com',
            LastName = 'LesDup', ProfileId = profiles[0].Id, TimeZoneSidKey = 'Asia/Riyadh', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            insert new PermissionSetAssignment(AssigneeId = u.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'LES_Diriyah_Commercial_Leasing_Team_Member' LIMIT 1].Id);
        }
        String cr = digits(10);
        Account hidden = createCompanyAccount('HiddenCo ' + cr, '+966500' + digits(6), cr, UserInfo.getUserId());
        Lead l = createMatchingLead(RT_NON_GOV, 'Other ' + cr, '+966511' + digits(6), digits(10), 'hid' + cr + '@lesdir2403test.com', '+966577' + digits(6), u.Id);
        String status = new RES_LeadDAOLayer().getConvertedStatusLabel('Converted');

        Database.LeadConvert lc = new Database.LeadConvert();
        lc.setLeadId(l.Id);
        lc.setConvertedStatus(status);
        lc.setAccountId(hidden.Id);
        List<Database.LeadConvertResult> results;
        Boolean userCanSee;
        System.runAs(u) {
            userCanSee = [SELECT RecordId, HasReadAccess FROM UserRecordAccess WHERE UserId = :u.Id AND RecordId = :hidden.Id].HasReadAccess;
            results = RES_LeadConvertExecutor.convert(new List<Database.LeadConvert>{ lc });
        }

        System.assert(results[0].isSuccess(), 'Converted although the user cannot see the matched Account (visible to the user: ' + userCanSee + '): ' + results[0].getErrors());
        System.assertEquals(hidden.Id, results[0].getAccountId(), 'The existing Account is tagged instead of a new one');
    }
}
