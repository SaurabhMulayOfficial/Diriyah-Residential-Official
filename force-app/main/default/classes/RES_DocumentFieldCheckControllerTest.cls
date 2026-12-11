@IsTest
private class RES_DocumentFieldCheckControllerTest {

    private static RES_Document_Field_Check__mdt cfg(String label, String path, String severity) {
        return new RES_Document_Field_Check__mdt(
            MasterLabel = label, Root_Object__c = 'Account', Field_Path__c = path, Severity__c = severity, Active__c = true
        );
    }

    @IsTest
    static void reportsBlankFieldsAndEmptyLookups() {
        Account parent = new Account(Name = 'Parent Co');
        insert parent;
        Account acc = new Account(Name = 'Child Co', ParentId = null, Phone = '   ');
        insert acc;

        RES_DocumentFieldCheckController.testConfigs = new List<RES_Document_Field_Check__mdt>{
            cfg('Phone', 'Phone', 'Error'),
            cfg('Parent website', 'Parent.Website', 'Warning'),
            cfg('Name', 'Name', 'Error')
        };

        Test.startTest();
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(acc.Id);
        Test.stopTest();

        System.assertEquals('Account', res.objectName);
        System.assertEquals(3, res.checkedCount);
        System.assertEquals(2, res.missing.size(), 'Name is populated, Phone is whitespace, Parent is empty');
        System.assertEquals('Error', res.missing[0].severity, 'Errors sort first');
        System.assertEquals('Warning', res.missing[1].severity);
        System.assertEquals('Parent', res.missing[1].path);
        System.assertEquals(true, res.missing[1].isLookup);
        System.assertEquals(1, res.missing[1].blockedCount);
        System.assertEquals(0, res.configIssues.size());
    }

    @IsTest
    static void conditionGatesTheRule() {
        Account acc = new Account(Name = 'Acme', Industry = 'Banking');
        insert acc;

        RES_Document_Field_Check__mdt gated = cfg('Phone', 'Phone', 'Error');
        gated.Condition_Path__c = 'Industry';
        gated.Condition_Operator__c = 'Equals';
        gated.Condition_Value__c = 'banking';
        RES_Document_Field_Check__mdt skipped = cfg('Website', 'Website', 'Error');
        skipped.Condition_Path__c = 'Industry';
        skipped.Condition_Operator__c = 'Not Equals';
        skipped.Condition_Value__c = 'Banking';

        RES_DocumentFieldCheckController.testConfigs = new List<RES_Document_Field_Check__mdt>{ gated, skipped };
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(acc.Id);

        System.assertEquals(1, res.missing.size());
        System.assertEquals('Phone', res.missing[0].path);
    }

    @IsTest
    static void emptyLookupIsReportedOnceAndRulesAreSkippedForOtherType() {
        Account acc = new Account(Name = 'Acme', Industry = 'Banking');
        insert acc;
        RES_Document_Field_Check__mdt a = cfg('Parent website', 'Parent.Website', 'Error');
        RES_Document_Field_Check__mdt b = cfg('Parent phone', 'Parent.Phone', 'Error');
        b.Fix_Owner__c = 'Operations';
        RES_Document_Field_Check__mdt gated = cfg('Fax', 'Fax', 'Error');
        gated.Condition_Path__c = 'Industry';
        gated.Condition_Operator__c = 'Equals';
        gated.Condition_Value__c = 'Energy';
        RES_DocumentFieldCheckController.testConfigs = new List<RES_Document_Field_Check__mdt>{ a, b, gated };
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(acc.Id);
        System.assertEquals(1, res.missing.size(), 'two dependent rules collapse into one lookup item; gated rule skipped');
        System.assertEquals(2, res.missing[0].blockedCount);
        System.assert(res.missing[0].message.contains('Select'));
    }

    @IsTest
    static void childRecordsAreCountedAndBadConfigIsReported() {
        Account acc = new Account(Name = 'Acme');
        insert acc;
        insert new List<Contact>{
            new Contact(LastName = 'A', AccountId = acc.Id, Email = 'a@example.com'),
            new Contact(LastName = 'B', AccountId = acc.Id),
            new Contact(LastName = 'C', AccountId = acc.Id)
        };

        RES_Document_Field_Check__mdt child = cfg('Contact email', 'Email', 'Error');
        child.Child_Object__c = 'Contact';
        child.Child_Lookup_Field__c = 'AccountId';

        RES_DocumentFieldCheckController.testConfigs = new List<RES_Document_Field_Check__mdt>{
            child, cfg('Bad field', 'Not_A_Field__c', 'Error'), cfg('Bad rel', 'Nope.Name', 'Error')
        };
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(acc.Id);

        System.assertEquals(1, res.missing.size());
        System.assertEquals(2, res.missing[0].missingCount);
        System.assertEquals(3, res.missing[0].totalCount);
        System.assertEquals(2, res.configIssues.size());
    }

    @IsTest
    static void documentPrefixIsDroppedFromGeneratedLabels() {
        Account acc = new Account(Name = 'Acme');
        insert acc;
        RES_DocumentFieldCheckController.testConfigs = new List<RES_Document_Field_Check__mdt>{
            cfg('Salutation', 'RES_Document_Salutation_Acc__c', 'Error')
        };
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(acc.Id);
        System.assertEquals(1, res.missing.size());
        System.assert(!res.missing[0].label.containsIgnoreCase('document'), res.missing[0].label);
    }

    @IsTest
    static void nullRecordIdReturnsEmptyResult() {
        System.assertEquals(0, RES_DocumentFieldCheckController.checkRecord(null).missing.size());
    }
}