/**
 * Class Name   : RES_UserRoleDAOLayer
 * Description  : DAO layer for UserRole. The role hierarchy rarely changes, so the
 *                (Id -> ParentRoleId) map is cached.
 */
public with sharing class RES_UserRoleDAOLayer extends RES_BaseDAOLayer {
    public RES_UserRoleDAOLayer() {}

    protected override String getSObjectName() {
        return 'UserRole';
    }

    /** The given role plus all of its ancestor roles, walking ParentRoleId upwards. */
    public Set<Id> getRoleAndAncestorIds(Id roleId) {
        Set<Id> result = new Set<Id>();
        if (roleId == null) {
            return result;
        }
        Map<Id, Id> parentByRole = new Map<Id, Id>();
        for (SObject r : executeQuery('SELECT Id, ParentRoleId FROM UserRole', 'AllRoleParents', true, null, AccessLevel.SYSTEM_MODE)) {
            parentByRole.put(r.Id, (Id) r.get('ParentRoleId'));
        }
        Id current = roleId;
        while (current != null && !result.contains(current)) {
            result.add(current);
            current = parentByRole.get(current);
        }
        return result;
    }
}
