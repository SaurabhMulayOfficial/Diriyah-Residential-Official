@IsTest
private class RES_AccountMatchDAOLayerTest {

    @IsTest
    static void returnsAccountsEvenWhenTheUserCannotSeeThem() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Diriyah Residential Sales Standard Profile' LIMIT 1];
        String uniq = String.valueOf(Math.abs(Crypto.getRandomLong())).left(10);
        User specialist = new User(
            Alias = 'amdao', Email = 'amdao' + uniq + '@dir2588test.com', Username = 'amdao' + uniq + '@dir2588test.com',
            LastName = 'AmDao', ProfileId = p.Id, TimeZoneSidKey = 'Asia/Riyadh', LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert specialist;
            insert new PermissionSetAssignment(AssigneeId = specialist.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'RES_Diriyah_Residential_Sales_Relationship_Manager_Permission_Set' LIMIT 1].Id);
        }
        Account hidden = RES_TestDataFactory.createAccountWithName('Hidden Match Account');

        Map<Id, Account> types;
        Map<Id, Account> names;
        System.runAs(specialist) {
            types = new RES_AccountMatchDAOLayer().getAccountTypesByIds(new Set<Id>{ hidden.Id });
            names = new RES_AccountMatchDAOLayer().getAccountNamesAndTypesByIds(new Set<Id>{ hidden.Id });
        }

        System.assert(types.containsKey(hidden.Id), 'Found although the user cannot read the Account');
        System.assertEquals(false, types.get(hidden.Id).IsPersonAccount);
        System.assertEquals('Hidden Match Account', names.get(hidden.Id).Name);
    }

    @IsTest
    static void emptyInputGivesEmptyMap() {
        System.assert(new RES_AccountMatchDAOLayer().getAccountTypesByIds(null).isEmpty());
        System.assert(new RES_AccountMatchDAOLayer().getAccountNamesAndTypesByIds(new Set<Id>()).isEmpty());
    }
}
