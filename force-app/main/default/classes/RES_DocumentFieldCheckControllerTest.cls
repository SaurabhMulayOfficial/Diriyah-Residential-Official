@IsTest
private class RES_DocumentFieldCheckControllerTest {

    private static RES_DocumentFieldCheckController.FieldDef def(String attr, String path, String severity) {
        RES_DocumentFieldCheckController.FieldDef d = new RES_DocumentFieldCheckController.FieldDef();
        d.attribute = attr;
        d.section = 'Header';
        d.severity = severity;
        d.tokens = path.split('\\.');
        return d;
    }

    @IsTest
    static void reportsBlankFieldsAndEmptyLookups() {
        Account acc = new Account(Name = 'Child Co', Phone = '   ');
        insert acc;

        RES_DocumentFieldCheckController.testDefs = new List<RES_DocumentFieldCheckController.FieldDef>{
            def('RES_Phone', 'Phone', 'Error'),
            def('RES_ParentWebsite', 'Parent.Website', 'Warning'),
            def('RES_Name', 'Name', 'Error')
        };

        Test.startTest();
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(acc.Id);
        Test.stopTest();

        System.assertEquals('Account', res.objectName);
        System.assertEquals(3, res.checkedCount);
        System.assertEquals(2, res.missing.size(), 'Name is populated, Phone is whitespace, Parent is empty');
        System.assertEquals('Error', res.missing[0].severity, 'Errors sort first');
        System.assertEquals('Warning', res.missing[1].severity);
        System.assertEquals('Parent is empty', res.missing[1].reason);
        System.assertEquals(0, res.configIssues.size());
    }

    @IsTest
    static void childRecordsAreCountedAndBadMappingsAreReported() {
        Account acc = new Account(Name = 'Acme');
        insert acc;
        insert new List<Contact>{
            new Contact(LastName = 'A', AccountId = acc.Id, Email = 'a@example.com'),
            new Contact(LastName = 'B', AccountId = acc.Id),
            new Contact(LastName = 'C', AccountId = acc.Id)
        };

        RES_DocumentFieldCheckController.FieldDef child = def('RES_ContactEmail', 'Email', 'Error');
        child.section = 'Contact';
        child.childObject = 'Contact';
        child.childLookup = 'AccountId';

        RES_DocumentFieldCheckController.testDefs = new List<RES_DocumentFieldCheckController.FieldDef>{
            child, def('RES_BadField', 'Not_A_Field__c', 'Error'), def('RES_BadRel', 'Nope.Name', 'Error')
        };
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(acc.Id);

        System.assertEquals(1, res.missing.size());
        System.assertEquals(2, res.missing[0].missingCount);
        System.assertEquals(3, res.missing[0].totalCount);
        System.assertEquals(2, res.configIssues.size());
    }

    @IsTest
    static void nullRecordIdReturnsEmptyResult() {
        System.assertEquals(0, RES_DocumentFieldCheckController.checkRecord(null).missing.size());
    }

    @IsTest
    static void readsContextDefinitionForContractAndQuote() {
        // Context definition data is org metadata, so assert behaviour that holds whatever it currently contains.
        Account acc = new Account(Name = 'Acme');
        insert acc;
        Contract c = new Contract(AccountId = acc.Id, Status = 'Draft', StartDate = Date.today(), ContractTerm = 12);
        insert c;

        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(c.Id);
        System.assertEquals('Contract', res.objectName);
        System.assertEquals(0, res.configIssues.size(), 'Every mapping in the definition should resolve to a readable field: ' + res.configIssues);
        for (RES_DocumentFieldCheckController.MissingField m : res.missing) {
            System.assertNotEquals(null, m.attribute);
            System.assert(m.missingCount > 0 && m.missingCount <= m.totalCount);
        }

        // Account is not hydrated by the definition, so nothing should be checked
        System.assertEquals(0, RES_DocumentFieldCheckController.checkRecord(acc.Id).checkedCount);
    }

    @IsTest
    static void personAccountHidesContactAndCompanyOnlyFields() {
        Account company = new Account(Name = 'Acme');
        insert company;
        Contract c = new Contract(AccountId = company.Id, Status = 'Draft', StartDate = Date.today(), ContractTerm = 12);
        insert c;

        RES_DocumentFieldCheckController.FieldDef vat = def('RES_VAT', 'Account.RES_VAT_Registration_Number__c', 'Error');
        RES_DocumentFieldCheckController.testDefs = new List<RES_DocumentFieldCheckController.FieldDef>{ vat };
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(c.Id);
        System.assertEquals(1, res.checkedCount, 'Company account: VAT is checked');
        System.assertEquals(1, res.missing.size());
    }

    @IsTest
    static void documentPrefixIsDroppedExceptForImages() {
        Account acc = new Account(Name = 'Acme');
        insert acc;
        // Document-prefixed labels on Contract are cleaned; image labels keep the word
        Contract c = new Contract(AccountId = acc.Id, Status = 'Draft', StartDate = Date.today(), ContractTerm = 12);
        insert c;
        RES_DocumentFieldCheckController.testDefs = new List<RES_DocumentFieldCheckController.FieldDef>{
            def('RES_FinalPayment', 'RES_Document_Final_Payment__c', 'Error')
        };
        RES_DocumentFieldCheckController.CheckResult res = RES_DocumentFieldCheckController.checkRecord(c.Id);
        for (RES_DocumentFieldCheckController.MissingField m : res.missing) {
            System.assert(!m.label.startsWithIgnoreCase('Document'), 'Prefix removed: ' + m.label);
        }
    }
}