/**
 * @description Tests for RES_GroupMemberDAOLayer.
 */
@isTest
private class RES_GroupMemberDAOLayerTest {

    private static User createUser() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        String uniq = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User u = new User(
            Alias = 'gmt' + uniq.left(4),
            Email = 'gmtest' + uniq + '@example.com',
            EmailEncodingKey = 'UTF-8',
            LastName = 'GMTest',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            ProfileId = p.Id,
            TimeZoneSidKey = 'America/Los_Angeles',
            Username = 'gmtest' + uniq + '@example.com.test'
        );
        insert u;
        return u;
    }

    @isTest
    static void testMembersByIdsAndNamesAndParents() {
        User u = createUser();
        Group parent = new Group(Name = 'GMT Parent', DeveloperName = 'GMT_Parent');
        Group child = new Group(Name = 'GMT Child', DeveloperName = 'GMT_Child');
        insert new List<Group>{ parent, child };

        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new List<GroupMember>{
                new GroupMember(GroupId = parent.Id, UserOrGroupId = u.Id),
                new GroupMember(GroupId = parent.Id, UserOrGroupId = UserInfo.getUserId()),
                new GroupMember(GroupId = child.Id, UserOrGroupId = u.Id)
            };
        }

        RES_GroupMemberDAOLayer dao = new RES_GroupMemberDAOLayer();
        Test.startTest();
        Map<Id, Set<Id>> byIds = dao.getGroupMembersByIds(new Set<Id>{ parent.Id, child.Id });
        Map<String, Set<String>> byNames = dao.getGroupMembersByGroupNames(new Set<String>{ 'GMT_Parent' });
        Set<Id> parents = dao.getParentGroupIds(new Set<Id>{ u.Id });
        Test.stopTest();

        Assert.isTrue(byIds.get(parent.Id).contains(u.Id), 'Parent group should contain user');
        Assert.areEqual(2, byIds.get(parent.Id).size(), 'Parent group should have two members');
        Assert.isTrue(byIds.get(child.Id).contains(u.Id), 'Child group should contain user');
        Assert.isTrue(byNames.get('GMT_Parent').contains(u.Email), 'Email should be returned');
        Assert.isTrue(parents.contains(parent.Id) && parents.contains(child.Id), 'Both groups are parents');
    }

    @isTest
    static void testEmptyInputs() {
        RES_GroupMemberDAOLayer dao = new RES_GroupMemberDAOLayer();
        Assert.isTrue(dao.getGroupMembersByGroupNames(null).isEmpty(), 'null names -> empty');
        Assert.isTrue(dao.getGroupMembersByGroupNames(new Set<String>()).isEmpty(), 'empty names -> empty');
        Assert.isTrue(dao.getParentGroupIds(null).isEmpty(), 'null members -> empty');
        Assert.isTrue(dao.getParentGroupIds(new Set<Id>()).isEmpty(), 'empty members -> empty');
        Assert.isTrue(dao.getGroupMembersByIds(new Set<Id>()).isEmpty(), 'empty ids -> empty');
    }
}
