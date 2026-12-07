/**
 * Class Name   : RES_LeadDeduplicationDAOLayer
 * Description  : Data Access Object (DAO) layer for the Lead_Deduplication_Rule__mdt object.
 *                Provides standardized methods for querying and retrieving
 *                Lead_Deduplication_Rule__mdt records within the application.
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
 * 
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

public without sharing class RES_LeadDeduplicationDAOLayer extends RES_BaseDAOLayer {

    protected override String getSObjectName() {
        return 'Lead_Deduplication_Rule__mdt';
    }

    public List<Lead_Deduplication_Rule__mdt> getAllRules(String recordTypeName){
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('recordTypeName', recordTypeName);
        String soql = 'SELECT Action__c , Record_Types__c, Lead_Status__c, Assigned_To__c , Source__c, Allow_Creation_Notify_Queue__c, Block_Notification_Queue__c, Allow_Creation_Notify_User__c, Notify_Existing_Owner__c, Notification_Template__c FROM Lead_Deduplication_Rule__mdt WHERE Record_Types__c = :recordTypeName';
        return (List<Lead_Deduplication_Rule__mdt>) executeQuery(soql, 'getAllRules'+recordTypeName, true, bindVars, AccessLevel.SYSTEM_MODE);
    }
    
}