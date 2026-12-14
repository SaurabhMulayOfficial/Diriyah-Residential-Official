/**
 * DIR-2068 - Commercial Leasing lead status / sub-status lifecycle.
 * Covers the derive-status flow, the conditional-field validation rules,
 * stale-field clearing and referral routing for both leasing record types.
 */
@IsTest
private class LES_LeadStatusLifecycleTest {

    // Takes the first allowed value of the restricted picklist, so the tests do not depend on a specific value
    private static String spaceValue() {
        return Lead.LES_Required_Space_Range__c.getDescribe().getPicklistValues()[0].getValue();
    }

    private static final String RT_GOV = 'LES_Government_Commercial_Leasing';
    private static final String RT_NON_GOV = 'LES_Non_Government_Commercial_Leasing';

    private static Id rtId(String devName) {
        return Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get(devName).getRecordTypeId();
    }

    private static List<Lead> buildLeads(String rtName, Integer count, String prefix, String subStatus) {
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < count; i++) {
            leads.add(new Lead(
                LastName = prefix + i,
                Company = prefix + 'Co' + i,
                Email = prefix.toLowerCase() + i + '@lesdir2068test.com',
                RecordTypeId = rtId(rtName),
                RES_Lead_Sub_Status__c = subStatus
            ));
        }
        return leads;
    }

    private static void insertAllowDuplicates(List<Lead> leads) {
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        List<Database.SaveResult> results = Database.insert(leads, opts);
        for (Database.SaveResult r : results) {
            System.assert(r.isSuccess(), 'Insert failed: ' + r.getErrors());
        }
    }

    private static String statusOf(Id leadId) {
        return [SELECT Status FROM Lead WHERE Id = :leadId].Status;
    }

    @IsTest
    static void insertWithoutSubStatusIsNew() {
        List<Lead> leads = buildLeads(RT_NON_GOV, 1, 'AaNew', null);
        insertAllowDuplicates(leads);
        System.assertEquals('01', statusOf(leads[0].Id));
    }

    @IsTest
    static void subStatusMapsToStatusGovernment() {
        assertMappings(RT_GOV, 'Gv');
    }

    @IsTest
    static void subStatusMapsToStatusNonGovernment() {
        assertMappings(RT_NON_GOV, 'Ng');
    }

    private static void assertMappings(String rtName, String prefix) {
        Map<String, String> expected = new Map<String, String>{
            '131' => '02', '171' => '02', '251' => '05', '221' => 'Archive', '191' => 'Archive'
        };
        List<Lead> leads = buildLeads(rtName, 1, prefix + 'Map', null);
        insertAllowDuplicates(leads);
        Lead l = leads[0];
        for (String sub : expected.keySet()) {
            l.RES_Lead_Sub_Status__c = sub;
            update l;
            System.assertEquals(expected.get(sub), statusOf(l.Id), 'Sub-status ' + sub);
        }
        l.RES_Lead_Sub_Status__c = null;
        update l;
        System.assertEquals('01', statusOf(l.Id), 'Blank sub-status maps to New');
    }

    @IsTest
    static void insertWithSubStatusDerivesStatus() {
        List<Lead> leads = buildLeads(RT_GOV, 1, 'InsSub', '251');
        insertAllowDuplicates(leads);
        System.assertEquals('05', statusOf(leads[0].Id));
    }

    @IsTest
    static void bulkInsertAndUpdateDeriveStatus() {
        Integer n = 50;
        List<Lead> leads = buildLeads(RT_NON_GOV, n, 'Bulk', '251');
        insertAllowDuplicates(leads);
        for (Lead l : [SELECT Status FROM Lead WHERE Id IN :leads]) {
            System.assertEquals('05', l.Status);
        }
        for (Lead l : leads) {
            l.RES_Lead_Sub_Status__c = '131';
        }
        update leads;
        for (Lead l : [SELECT Status FROM Lead WHERE Id IN :leads]) {
            System.assertEquals('02', l.Status);
        }
    }

    @IsTest
    static void notInterestedRequiresReason() {
        List<Lead> leads = buildLeads(RT_GOV, 1, 'NiReason', null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = '151';
        try {
            update leads[0];
            System.assert(false, 'Expected validation error');
        } catch (DmlException e) {
            System.assert(e.getMessage().contains('Reason is required'), e.getMessage());
        }
        leads[0].RES_Reason__c = 'Price';
        update leads[0];
        System.assertEquals('05', statusOf(leads[0].Id));
    }

    @IsTest
    static void otherReasonRequiresDetails() {
        List<Lead> leads = buildLeads(RT_NON_GOV, 1, 'OtherRsn', null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = '151';
        leads[0].RES_Reason__c = 'Others';
        try {
            update leads[0];
            System.assert(false, 'Expected validation error for missing Reason Details');
        } catch (DmlException e) {
            System.assert(e.getMessage().contains('Reason Details is required'), e.getMessage());
        }
        leads[0].LES_Reason_Details__c = 'Prefers a different city';
        update leads[0];
        System.assertEquals('05', statusOf(leads[0].Id));
    }

    @IsTest
    static void leavingNotInterestedClearsReasonDetails() {
        List<Lead> leads = buildLeads(RT_GOV, 1, 'ClrDetails', null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = '151';
        leads[0].RES_Reason__c = 'Others';
        leads[0].LES_Reason_Details__c = 'Some detail';
        update leads[0];
        leads[0].RES_Lead_Sub_Status__c = '131';
        update leads[0];
        Lead reloaded = [SELECT RES_Reason__c, LES_Reason_Details__c FROM Lead WHERE Id = :leads[0].Id];
        System.assertEquals(null, reloaded.RES_Reason__c);
        System.assertEquals(null, reloaded.LES_Reason_Details__c);
    }

    @IsTest
    static void optionalFollowUpFieldsSaveWithNewTypes() {
        List<Lead> leads = buildLeads(RT_GOV, 1, 'OptFlds', null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = '251';
        leads[0].LES_District__c = 'Diriyah Square';
        leads[0].LES_Unit__c = 'Unit 12';
        leads[0].LES_Required_Space_Range__c = spaceValue();
        leads[0].LES_Notification_Date__c = Date.today().addDays(14);
        leads[0].LES_Parking_Spaces__c = 4;
        update leads[0];
        Lead reloaded = [SELECT Status, LES_District__c, LES_Unit__c, LES_Parking_Spaces__c FROM Lead WHERE Id = :leads[0].Id];
        System.assertEquals('05', reloaded.Status);
        System.assertEquals('Diriyah Square', reloaded.LES_District__c);
        System.assertEquals('Unit 12', reloaded.LES_Unit__c);
        System.assertEquals(4, reloaded.LES_Parking_Spaces__c);
    }

    @IsTest
    static void referralRequiresOccupancyType() {
        List<Lead> leads = buildLeads(RT_NON_GOV, 1, 'RefType', null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = '281';
        try {
            update leads[0];
            System.assert(false, 'Expected validation error for blank Occupancy Type');
        } catch (DmlException e) {
            System.assert(e.getMessage().contains('Occupancy Type is required'), e.getMessage());
        }
        leads[0].LES_Occupancy_Type__c = 'Residential Sales';
        update leads[0];
        System.assertEquals('02', statusOf(leads[0].Id));
    }

    @IsTest
    static void leavingNotInterestedClearsReason() {
        List<Lead> leads = buildLeads(RT_GOV, 1, 'ClrReason', null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = '151';
        leads[0].RES_Reason__c = 'Timing';
        update leads[0];
        leads[0].RES_Lead_Sub_Status__c = '131';
        update leads[0];
        Lead reloaded = [SELECT Status, RES_Reason__c FROM Lead WHERE Id = :leads[0].Id];
        System.assertEquals('02', reloaded.Status);
        System.assertEquals(null, reloaded.RES_Reason__c, 'Reason is cleared when leaving Not Interested');
    }

    @IsTest
    static void leavingReferralClearsOccupancyType() {
        List<Lead> leads = buildLeads(RT_GOV, 1, 'ClrOcc', null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = '281';
        leads[0].LES_Occupancy_Type__c = 'Specialty Leasing';
        update leads[0];
        leads[0].RES_Lead_Sub_Status__c = '131';
        update leads[0];
        Lead reloaded = [SELECT Status, LES_Occupancy_Type__c FROM Lead WHERE Id = :leads[0].Id];
        System.assertEquals('02', reloaded.Status);
        System.assertEquals(null, reloaded.LES_Occupancy_Type__c, 'Occupancy Type is cleared when leaving Referred to Leasing');
    }

    @IsTest
    static void referralRoutesToConfiguredQueue() {
        List<Group> retailQueue = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'RES_Retail_Leasing_Queue' LIMIT 1];
        if (retailQueue.isEmpty()) {
            return; // queue not present in this org
        }
        List<Lead> leads = buildLeads(RT_GOV, 1, 'RefRoute', null);
        insertAllowDuplicates(leads);
        Test.startTest();
        leads[0].RES_Lead_Sub_Status__c = '281';
        leads[0].LES_Occupancy_Type__c = 'Retail Leasing';
        update leads[0];
        Test.getEventBus().deliver(); // owner change is done by the Ownership Reassignment platform event
        Test.stopTest();
        Lead reloaded = [SELECT Status, OwnerId FROM Lead WHERE Id = :leads[0].Id];
        System.assertEquals('02', reloaded.Status);
        System.assertEquals(retailQueue[0].Id, reloaded.OwnerId, 'Retail referral goes to the Retail Leasing queue');
    }

    // Regression for the UAT error: a leasing user who owns the lead must be able to refer it.
    // The owner change is made by the platform event (system context), so LES_Restrict_Lead_Owner_Change is not hit.
    @IsTest
    static void referralByLeasingUserMovesLeadToQueue() {
        List<Profile> profiles = [SELECT Id FROM Profile WHERE Name = 'Diriyah Commercial Leasing Standard Profile' LIMIT 1];
        List<Group> retailQueue = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'RES_Retail_Leasing_Queue' LIMIT 1];
        if (profiles.isEmpty() || retailQueue.isEmpty()) {
            return; // profile or queue not present in this org
        }
        User u = new User(
            Alias = 'lesref', Email = 'lesref@lesdir2068test.com', Username = 'lesref@lesdir2068test.com.dir',
            LastName = 'LesRefUser', ProfileId = profiles[0].Id, TimeZoneSidKey = 'Asia/Riyadh',
            LocaleSidKey = 'en_US', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        insert u;
        List<Lead> leads = buildLeads(RT_GOV, 1, 'RefByUser', null);
        leads[0].OwnerId = u.Id;
        insertAllowDuplicates(leads);
        Test.startTest();
        System.runAs(u) {
            Lead x = new Lead(Id = leads[0].Id, RES_Lead_Sub_Status__c = '281', LES_Occupancy_Type__c = 'Retail Leasing');
            update x; // must not throw: the user is not changing the owner directly
        }
        Test.getEventBus().deliver();
        Test.stopTest();
        Lead reloaded = [SELECT Status, OwnerId FROM Lead WHERE Id = :leads[0].Id];
        System.assertEquals('02', reloaded.Status);
        System.assertEquals(retailQueue[0].Id, reloaded.OwnerId, 'Lead is moved to the Retail Leasing queue');
    }

    @IsTest
    static void statusCannotBeEditedDirectlyByLeasingUser() {
        List<Profile> profiles = [SELECT Id FROM Profile WHERE Name = 'Diriyah Commercial Leasing Standard Profile' LIMIT 1];
        if (profiles.isEmpty()) {
            return; // profile not present in this org
        }
        User u = new User(
            Alias = 'lesu2068', Email = 'lesu2068@lesdir2068test.com', Username = 'lesu2068@lesdir2068test.com.dir',
            LastName = 'LesUser', ProfileId = profiles[0].Id, TimeZoneSidKey = 'Asia/Riyadh',
            LocaleSidKey = 'en_US', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        insert u;
        List<Lead> leads = buildLeads(RT_GOV, 1, 'StatusLock', null);
        leads[0].OwnerId = u.Id;
        insertAllowDuplicates(leads);
        System.runAs(u) {
            Lead l = new Lead(Id = leads[0].Id, Status = '02');
            try {
                update l;
                System.assert(false, 'Expected the derived-only validation rule to fire');
            } catch (DmlException e) {
                System.assert(e.getMessage().contains('derived from the Sub Status'), e.getMessage());
            }
            Lead ok = new Lead(Id = leads[0].Id, RES_Lead_Sub_Status__c = '131');
            update ok;
        }
        System.assertEquals('02', statusOf(leads[0].Id));
    }

    @IsTest
    static void qualifiedWithoutSpaceIsBlockedGovernment() {
        assertQualifiedNeedsSpace(RT_GOV, 'QGv');
    }

    @IsTest
    static void qualifiedWithoutSpaceIsBlockedNonGovernment() {
        assertQualifiedNeedsSpace(RT_NON_GOV, 'QNg');
    }

    // DIR-2069 AC01: the first Qualified attempt goes to the confirmation popup (the popup collects the space range);
    // the confirmed Qualified save is blocked until Required Space Range is filled.
    private static void assertQualifiedNeedsSpace(String rtName, String prefix) {
        List<Lead> leads = buildLeads(rtName, 1, prefix, null);
        insertAllowDuplicates(leads);
        leads[0].RES_Lead_Sub_Status__c = 'Qualified';
        update leads[0];
        Lead reloaded = [SELECT RES_Lead_Sub_Status__c, RES_Pending_Qualified_Review__c, IsConverted FROM Lead WHERE Id = :leads[0].Id];
        System.assertNotEquals('Qualified', reloaded.RES_Lead_Sub_Status__c, 'Qualified is reverted until the user confirms in the popup');
        System.assertEquals(true, reloaded.RES_Pending_Qualified_Review__c, 'The popup is triggered even without a space range');
        System.assertEquals(false, reloaded.IsConverted);

        // Proceed in the popup without a space range
        Lead confirm = new Lead(Id = leads[0].Id, Status = '04', RES_Lead_Sub_Status__c = 'Qualified', RES_Pending_Qualified_Review__c = false);
        try {
            update confirm;
            System.assert(false, 'Qualified without Required Space Range must be blocked');
        } catch (DmlException e) {
            System.assert(e.getMessage().contains('Required Space Range is mandatory'), e.getMessage());
        }

        // Proceed with a space range
        confirm.LES_Required_Space_Range__c = spaceValue();
        update confirm;
        System.assertEquals('Qualified', [SELECT RES_Lead_Sub_Status__c FROM Lead WHERE Id = :leads[0].Id].RES_Lead_Sub_Status__c);
    }

    @IsTest
    static void residentialQualifiedIsStillIntercepted() {
        Id resRt = rtId('RES_Individual');
        Lead l = new Lead(LastName = 'ResIntercept', Company = 'ResInterceptCo', Email = 'resicpt@lesdir2068test.com',
            MobilePhone = '+966500000078', LeadSource = 'Z06', RecordTypeId = resRt);
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        Database.insert(l, opts);
        l.RES_Lead_Sub_Status__c = 'Qualified';
        update l;
        Lead reloaded = [SELECT RES_Lead_Sub_Status__c, RES_Pending_Qualified_Review__c FROM Lead WHERE Id = :l.Id];
        System.assertNotEquals('Qualified', reloaded.RES_Lead_Sub_Status__c, 'Residential Qualified is reverted for the popup');
        System.assertEquals(true, reloaded.RES_Pending_Qualified_Review__c);
    }

    @IsTest
    static void residentialLeadsAreNotAffected() {
        Id resRt = rtId('RES_Individual');
        Lead l = new Lead(LastName = 'ResReg', Company = 'ResRegCo', Email = 'resreg@lesdir2068test.com',
            MobilePhone = '+966500000077', LeadSource = 'Z06', RecordTypeId = resRt);
        Database.DMLOptions opts = new Database.DMLOptions();
        opts.DuplicateRuleHeader.AllowSave = true;
        Database.insert(l, opts);
        l.RES_Lead_Sub_Status__c = '131';
        update l;
        System.assertEquals('02', statusOf(l.Id), 'Residential mapping still resolves its own row');
    }
}
