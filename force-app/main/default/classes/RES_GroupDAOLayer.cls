/**
 * =============================================================================
 * QUERY EXECUTION GUIDELINES
 * =============================================================================
 *
 * 1. Standard Query Execution
 *    Method:
 *      executeQuery(String soql,
 *                   String cacheSuffix,
 *                   Boolean useCache,
 *                   Map<String, Object> bindVars,
 *                   AccessLevel accessLevel)
 *    Usage Guidelines:
 *      - Enable caching ONLY for static queries where data does not change frequently.
 *      - For dynamic queries:
 *            • Set useCache = false
 *            • Set cacheSuffix = ''
 *
 * 2. Batch Query Execution
 *    Method:
 *      executeBatchQuery(String soql,
 *                        Map<String, Object> bindVars,
 *                        AccessLevel accessLevel)
 * =============================================================================
 */

public with sharing class RES_GroupDAOLayer extends RES_BaseDAOLayer {
    public RES_GroupDAOLayer() {}
    protected override String getSObjectName() {
        return 'Group';
    }

    public Map<String,Id> getQueueMappingbyIds(Set<String> queueDevNames){
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('queueDevNames', queueDevNames);
        String soql = 'SELECT Id, developerName FROM Group WHERE developerName IN: queueDevNames';
        List<Group> queue = executeQuery(soql, '' , false, bindVars, AccessLevel.SYSTEM_MODE);
        Map<String, Id> queueMapping = new Map<String, Id>();

        for(Group g: queue){
            queueMapping.put(g.DeveloperName, g.Id);
        }

        return queueMapping;
    }
    
    public Map<Id, String> getGroupsByDeveloperNames(Set<String> groupDeveloperNames){
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('groupDeveloperNames', groupDeveloperNames);
        String soql = 'SELECT Id, DeveloperName FROM Group WHERE DeveloperName IN : groupDeveloperNames';
        List<Group> groups = executeQuery(soql, '' , false, bindVars, AccessLevel.SYSTEM_MODE);
        Map<Id, String> groupMapping = new Map<Id, String>();

        for(Group grp : groups){
            if(!groupMapping.containsKey(grp.Id)){
                groupMapping.put(grp.Id, grp.DeveloperName);
            }
        }
        return groupMapping;
    }

    /**
     * Implicit role groups for a user: the "Role" group of their own role and the
     * "RoleAndSubordinates" group of their role and every ancestor role.
     */
    public Set<Id> getRoleGroupIds(Id ownRoleId, Set<Id> ownAndAncestorRoleIds) {
        Set<Id> result = new Set<Id>();
        if (ownRoleId == null) {
            return result;
        }
        Map<String, Object> bindVars = new Map<String, Object>{
            'ownRoleId' => ownRoleId,
            'roleIds' => ownAndAncestorRoleIds
        };
        String soql = 'SELECT Id FROM Group WHERE (Type = \'Role\' AND RelatedId = :ownRoleId) ' +
                      'OR (Type = \'RoleAndSubordinates\' AND RelatedId IN :roleIds)';
        for (SObject g : executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE)) {
            result.add(g.Id);
        }
        return result;
    }
}
