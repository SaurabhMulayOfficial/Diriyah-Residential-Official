/**
 * Class Name   : RES_UserDAOLayer
 * Description  : Data Access Object (DAO) layer for the User object.
 *                Provides standardized methods for querying and retrieving
 *                User records within the application.
 *
 * Framework Rule:
 *      - All DAO layers must extend RES_BaseDAOLayer.
 *      - Each implementation must override getSObjectName()
 *        to specify the associated SObject.
 */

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
 *    To get Map<id, Sobject> use executeQueryToMap(<Same Params as above>).
 * 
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
public with sharing class RES_UserDAOLayer extends RES_BaseDAOLayer {

    protected override String getSObjectName() {
        return 'User';
    }

    /**
     * @description Retrieves User and Role information for the current user.
     * @param userId The ID of the user to query.
     * @return List<User> containing UserRole information.
     */
    public List<User> getUserRoleInfo(Id userId) {
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('userId', userId);
        
        String soql = 'SELECT UserRole.DeveloperName FROM User WHERE Id = :userId LIMIT 1';
        
        // We set useCache to false for dynamic user session data
        return (List<User>) executeQuery(soql, 'currentUserRole', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    public Map<String, User> getUserByUsername(Set<String> userNames){
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('userNames', userNames);
        String soql = 'SELECT ID, Username, Email FROM User WHERE Username IN :userNames';
        Map<String, User> userMap = new Map<String, User>();
        List<User> users = (List<User>)executeQuery(soql, 'userByUsername', false, bindVars, AccessLevel.SYSTEM_MODE);
        for(User u : users){
            userMap.put(u.Username, u);
        }
        return userMap;
    }
    
    public List<User> getUsersById(Set<Id> userIdSet){
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('userIdSet', userIdSet);
        String soql = 'SELECT Id, Name, Email ' + 
                        'FROM User ' +
                        'WHERE Id IN : userIdSet';
        Map<String, User> userMap = new Map<String, User>();
        List<User> userLst = (List<User>) executeQuery(soql, 'getUsersById', false, bindVars, AccessLevel.SYSTEM_MODE);
        if(!userLst.isEmpty()){
            return userLst;
        }
        return null;
    }
    /**
 * @description Retrieves the Profile DeveloperName for a User.
 * @param userId User Id.
 * @return List<User> containing Profile DeveloperName.
 */
    public List<User> getUserProfileInfo(Id userId) {
        if (userId == null) {
        return new List<User>();
    }
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('userId', userId);
        String soql ='SELECT Id, ProfileId, Profile.Name FROM User WHERE Id = :userId LIMIT 1';
        return (List<User>) executeQuery(soql,'',false,bindVars,AccessLevel.SYSTEM_MODE);
    }

    /**
     * @description Retrieves active Users whose ManagerId is in the given set of manager Ids.
     *              Used to walk a management chain (e.g. building "my team" ownership sets).
     * @param managerIds The set of manager User Ids to match against.
     * @return List<User> the matching active direct reports.
     */
    public List<User> getActiveUsersByManagerIds(Set<Id> managerIds) {
        if (managerIds == null || managerIds.isEmpty()) {
            return new List<User>();
        }
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('managerIds', managerIds);
        String soql = 'SELECT Id FROM User WHERE IsActive = true AND ManagerId IN :managerIds';
        return (List<User>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    /**
     * Returns those of the given record Ids the user can read (UserRecordAccess), honouring sharing.
     */
    public Set<Id> getReadableRecordIds(Id userId, Set<Id> recordIds) {
        Set<Id> readable = new Set<Id>();
        if (userId == null || recordIds == null || recordIds.isEmpty()) {
            return readable;
        }
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('userId', userId);
        bindVars.put('recordIds', recordIds);
        String soql = 'SELECT RecordId FROM UserRecordAccess WHERE UserId = :userId AND RecordId IN :recordIds AND HasReadAccess = true';
        for (SObject record : executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE)) {
            readable.add((Id) record.get('RecordId'));
        }
        return readable;
    }
}
