/**
 * Class Name   : RES_ApprovalWorkItemDAOLayer
 * Description  : Data Access Object (DAO) layer for the ApprovalWorkItem object.
 *                Provides standardized methods for querying and retrieving
 *                ApprovalWorkItem records within the application.
 *
 * Framework Rule:
 *      - All DAO layers must extend RES_BaseDAOLayer.
 *      - Each implementation must override getSObjectName()
 *        to specify the associated SObject.
 */
public with sharing class RES_ApprovalWorkItemDAOLayer extends RES_BaseDAOLayer {
    protected override String getSObjectName() {
        return 'ApprovalWorkItem';
    }

    /**
     * DIR-869: Aggregate count of Rejected discount-approval work items per Quote,
     * used by RES_QuoteApprovalWorkItemService to detect the 3+ rejections escalation
     * scenario. Dynamic (useCache = false) since Status changes on every decision.
     */
    public List<AggregateResult> getRejectionCountsByQuoteIds(Set<Id> quoteIds) {
        if (quoteIds == null || quoteIds.isEmpty()) {
            return new List<AggregateResult>();
        }
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('quoteIds', quoteIds);

        String soql = 'SELECT RelatedRecordId quoteId, COUNT(Id) rejectionCount ' +
                      'FROM ApprovalWorkItem ' +
                      'WHERE RelatedRecordId IN :quoteIds ' +
                      'AND RelatedRecordObjectName = \'Quote\' ' +
                      'AND Status = \'Rejected\' ' +
                      'GROUP BY RelatedRecordId';
        return (List<AggregateResult>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    public List<ApprovalWorkItem> getApprovedWorkItemsByContractIds(Set<Id> contractIds) {
        if (contractIds == null || contractIds.isEmpty()) {
            return new List<ApprovalWorkItem>();
        }
        Map<String, Object> bindVars = new Map<String, Object>{ 'contractIds' => contractIds };
        String soql = 'SELECT Id, RelatedRecordId, Status, AssignedToId, AssignedTo.Name, LastModifiedDate ' +
                      'FROM ApprovalWorkItem ' +
                      'WHERE RelatedRecordId IN :contractIds ' +
                      'AND RelatedRecordObjectName = \'Contract\' ' +
                      'AND Status = \'Approved\' ' +
                      'ORDER BY LastModifiedDate DESC';
        return (List<ApprovalWorkItem>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    public List<ApprovalWorkItem> getApprovedFinanceWorkItemsByContractIds(Set<Id> contractIds) {
        if (contractIds == null || contractIds.isEmpty()) {
            return new List<ApprovalWorkItem>();
        }
        Map<String, Object> bindVars = new Map<String, Object>{ 'contractIds' => contractIds };
        String soql = 'SELECT Id, RelatedRecordId, Status, CreatedDate ' +
                      'FROM ApprovalWorkItem ' +
                      'WHERE RelatedRecordId IN :contractIds ' +
                      'AND RelatedRecordObjectName = \'Contract\' ' +
                      'AND Status = \'Approved\' ' +
                      'AND AssignedTo.Name = \'Finance Team\' ' +
                      'ORDER BY CreatedDate DESC';
        return (List<ApprovalWorkItem>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    /**
     * My Approvals component: work items still awaiting a decision that are assigned
     * to the user directly OR to any group / queue / role group the user belongs to.
     * SYSTEM_MODE is intentional - eligibility is enforced by the assigneeIds filter.
     */
    public List<ApprovalWorkItem> getAssignedWorkItems(Set<Id> assigneeIds, String relatedObjectName, Id relatedRecordId, Integer maxRows) {
        if (assigneeIds == null || assigneeIds.isEmpty()) {
            return new List<ApprovalWorkItem>();
        }
        Map<String, Object> bindVars = new Map<String, Object>{ 'assigneeIds' => assigneeIds };
        String soql = 'SELECT Id, Name, Status, AssignedToId, AssignedTo.Name, RelatedRecordId, RelatedRecordObjectName, ' +
                      'ApprovalConditionName, CreatedDate, RES_Approval_Request_Remarks__c, RES_SLA_End_Date__c ' +
                      'FROM ApprovalWorkItem ' +
                      'WHERE Status = \'Assigned\' AND AssignedToId IN :assigneeIds ';
        if (relatedRecordId != null) {
            soql += 'AND RelatedRecordId = :relatedRecordId ';
            bindVars.put('relatedRecordId', relatedRecordId);
        } else if (String.isNotBlank(relatedObjectName)) {
            soql += 'AND RelatedRecordObjectName = :relatedObjectName ';
            bindVars.put('relatedObjectName', relatedObjectName);
        }
        soql += 'ORDER BY CreatedDate DESC LIMIT ' + Math.min(Math.max(maxRows == null ? 200 : maxRows, 1), 500);
        return (List<ApprovalWorkItem>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    public List<ApprovalWorkItem> getAssignedWorkItemById(Id workItemId, Set<Id> assigneeIds) {
        if (workItemId == null || assigneeIds == null || assigneeIds.isEmpty()) {
            return new List<ApprovalWorkItem>();
        }
        Map<String, Object> bindVars = new Map<String, Object>{ 'workItemId' => workItemId, 'assigneeIds' => assigneeIds };
        String soql = 'SELECT Id, Status, AssignedToId, RelatedRecordId, RelatedRecordObjectName ' +
                      'FROM ApprovalWorkItem ' +
                      'WHERE Id = :workItemId AND Status = \'Assigned\' AND AssignedToId IN :assigneeIds LIMIT 1';
        return (List<ApprovalWorkItem>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    /** My Approvals (object picker): pending work-item counts per object for the given assignees. */
    public List<AggregateResult> getAssignedCountsByObject(Set<Id> assigneeIds) {
        if (assigneeIds == null || assigneeIds.isEmpty()) {
            return new List<AggregateResult>();
        }
        Map<String, Object> bindVars = new Map<String, Object>{ 'assigneeIds' => assigneeIds };
        String soql = 'SELECT RelatedRecordObjectName objName, COUNT(Id) cnt ' +
                      'FROM ApprovalWorkItem ' +
                      'WHERE Status = \'Assigned\' AND AssignedToId IN :assigneeIds ' +
                      'GROUP BY RelatedRecordObjectName';
        return (List<AggregateResult>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }

    /** Bulk eligibility check: one query for every selected work item still assigned to the user / their groups. */
    public List<ApprovalWorkItem> getAssignedWorkItemsByIds(Set<Id> workItemIds, Set<Id> assigneeIds) {
        if (workItemIds == null || workItemIds.isEmpty() || assigneeIds == null || assigneeIds.isEmpty()) {
            return new List<ApprovalWorkItem>();
        }
        Map<String, Object> bindVars = new Map<String, Object>{ 'workItemIds' => workItemIds, 'assigneeIds' => assigneeIds };
        String soql = 'SELECT Id, Status, AssignedToId, RelatedRecordId, RelatedRecordObjectName ' +
                      'FROM ApprovalWorkItem ' +
                      'WHERE Id IN :workItemIds AND Status = \'Assigned\' AND AssignedToId IN :assigneeIds';
        return (List<ApprovalWorkItem>) executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE);
    }
}
