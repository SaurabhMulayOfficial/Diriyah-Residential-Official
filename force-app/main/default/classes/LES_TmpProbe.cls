@IsTest
private class LES_TmpProbe {
    private static String d(Integer n) { return String.valueOf(Math.abs(Crypto.getRandomLong())).leftPad(n, '7').left(n); }

    @IsTest
    static void probe() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Diriyah Commercial Leasing Standard Profile' LIMIT 1];
        String uniq = d(8);
        User u = new User(Alias = 'lesprb', Email = 'lesprb' + uniq + '@probe.com', Username = 'lesprb' + uniq + '@probe.com', LastName = 'LesPrb', ProfileId = p.Id,
            TimeZoneSidKey = 'Asia/Riyadh', LocaleSidKey = 'en_US', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'LES_Diriyah_Commercial_Leasing_Team_Member' LIMIT 1].Id);
        }
        Database.DMLOptions o = new Database.DMLOptions(); o.DuplicateRuleHeader.AllowSave = true;
        Account hidden = new Account(Name = 'HiddenProbe ' + uniq, RES_Identification_Type__c = 'ZIT04', RES_CR_number__c = d(10),
            RecordTypeId = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get('RES_Company').getRecordTypeId(), OwnerId = UserInfo.getUserId());
        Database.insert(hidden, o);
        Lead l = new Lead(FirstName = 'P', LastName = 'Lead', Company = hidden.Name, Email = 'p' + uniq + '@probe.com', OwnerId = u.Id,
            RecordTypeId = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get('LES_Non_Government_Commercial_Leasing').getRecordTypeId(),
            LES_Required_Space_Range__c = Lead.LES_Required_Space_Range__c.getDescribe().getPicklistValues()[0].getValue());
        Database.insert(l, o);
        List<Lead> leads = new RES_LeadDAOLayer().getLeadsBySLAStatus(new Set<Id>{ l.Id });
        LES_LeadConversionMatcher.mockedAccountMatches = new Map<Id, Id>{ l.Id => hidden.Id };
        String msg = '';
        System.runAs(u) {
            LES_LeadConversionService.Outcome out = LES_LeadConversionService.convert(leads);
            msg += 'failures=' + out.failures + ' results=' + out.results.size();
            for (Database.LeadConvertResult r : out.results) { msg += ' success=' + r.isSuccess() + ' errs=' + r.getErrors(); }
        }
        System.assert(false, msg);
    }
}
