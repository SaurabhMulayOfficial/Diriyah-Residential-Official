/**
 * ==============================================================================
 * Class Name    : RES_MyApprovalsService
 * Description   : Business logic for the generic "My Approvals" LWC.
 *
 *                 Matching strategy (role names rarely line up with approval step
 *                 names, e.g. "Senior Director" vs "ED Director"), so instead of
 *                 matching roles we match ASSIGNMENT:
 *                   ApprovalWorkItem.AssignedToId IN
 *                     { current user,
 *                       every public group / queue the user is (nested) member of,
 *                       the user's implicit role groups }
 *
 *                 Object scoping uses the record Id key prefix: the component's
 *                 record Id (or objectApiName) is resolved to its sObject and only
 *                 work items whose RelatedRecordObjectName matches are returned.
 *
 *                 Decisions are NOT made with the Connect/REST API. They are handed
 *                 to the system-mode autolaunched flow
 *                 RES_Autolaunched_Flow_Submit_Approval_Decision, after the server
 *                 re-validates that the current user is eligible for the work item.
 * Author        : Saurabh Mulay
 * Company       : Globant Inc
 * ==============================================================================
 */
public with sharing class RES_MyApprovalsService {

    public static final String SCOPE_RECORD = 'RECORD';
    public static final String SCOPE_OBJECT = 'OBJECT';
    public static final String SCOPE_ALL    = 'ALL';

    private static final String DECISION_FLOW = 'RES_Autolaunched_Flow_Submit_Approval_Decision';
    private static final Integer MAX_GROUP_DEPTH = 6;
    private static final Integer MAX_ITEMS = 200;

    public class ApprovalItem {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String stepName;
        @AuraEnabled public String assignedToName;
        @AuraEnabled public Boolean assignedViaGroup;
        @AuraEnabled public Id relatedRecordId;
        @AuraEnabled public String relatedRecordName;
        @AuraEnabled public String relatedObjectName;
        @AuraEnabled public String relatedObjectLabel;
        @AuraEnabled public String requestRemarks;
        @AuraEnabled public Datetime createdDate;
        @AuraEnabled public Datetime slaEndDate;
        @AuraEnabled public Boolean isOverdue;
    }

    public class ApprovalResult {
        @AuraEnabled public List<ApprovalItem> items = new List<ApprovalItem>();
        @AuraEnabled public String scope;
        @AuraEnabled public String objectName;
        @AuraEnabled public String objectLabel;
        @AuraEnabled public Boolean hasRecordContext = false;
    }

    public class DecisionResult {
        @AuraEnabled public Boolean isSuccess = false;
        @AuraEnabled public String message;
    }

    /** Test seam: lets tests supply assignee ids without relying on org group data. */
    @TestVisible private static Set<Id> assigneeIdsOverride;
    /** Test seam: ApprovalWorkItem rows cannot be created via DML, so tests inject them here. */
    @TestVisible private static List<ApprovalWorkItem> workItemsOverride;
    @TestVisible private static List<ApprovalWorkItem> eligibleOverride;
    @TestVisible private static Map<String, Object> flowResultOverride;

    // ------------------------------------------------------------------ queries

    public static ApprovalResult getMyApprovals(Id recordId, String objectApiName, String scope) {
        ApprovalResult result = new ApprovalResult();

        String objectName = resolveObjectName(recordId, objectApiName);
        result.hasRecordContext = recordId != null;
        result.objectName = objectName;
        result.objectLabel = labelFor(objectName);

        String effectiveScope = String.isBlank(scope) ? (recordId != null ? SCOPE_RECORD : (objectName != null ? SCOPE_OBJECT : SCOPE_ALL)) : scope.toUpperCase();
        if (effectiveScope == SCOPE_RECORD && recordId == null) {
            effectiveScope = objectName != null ? SCOPE_OBJECT : SCOPE_ALL;
        }
        if (effectiveScope == SCOPE_OBJECT && objectName == null) {
            effectiveScope = SCOPE_ALL;
        }
        result.scope = effectiveScope;

        Set<Id> assigneeIds = resolveAssigneeIds(UserInfo.getUserId());
        List<ApprovalWorkItem> workItems = workItemsOverride != null ? workItemsOverride
            : new RES_ApprovalWorkItemDAOLayer().getAssignedWorkItems(
                assigneeIds,
                effectiveScope == SCOPE_ALL ? null : objectName,
                effectiveScope == SCOPE_RECORD ? recordId : null,
                MAX_ITEMS
            );

        Map<Id, String> recordNames = resolveRecordNames(workItems);
        Datetime now = Datetime.now();
        Map<String, String> labelCache = new Map<String, String>();

        for (ApprovalWorkItem w : workItems) {
            ApprovalItem item = new ApprovalItem();
            item.id = w.Id;
            item.name = w.Name;
            item.stepName = w.ApprovalConditionName;
            item.assignedViaGroup = w.AssignedToId != UserInfo.getUserId();
            item.assignedToName = w.AssignedTo?.Name;
            item.relatedRecordId = w.RelatedRecordId;
            item.relatedRecordName = recordNames.get(w.RelatedRecordId);
            item.relatedObjectName = w.RelatedRecordObjectName;
            if (!labelCache.containsKey(w.RelatedRecordObjectName)) {
                labelCache.put(w.RelatedRecordObjectName, labelFor(w.RelatedRecordObjectName));
            }
            item.relatedObjectLabel = labelCache.get(w.RelatedRecordObjectName);
            item.requestRemarks = w.RES_Approval_Request_Remarks__c;
            item.createdDate = w.CreatedDate;
            item.slaEndDate = w.RES_SLA_End_Date__c;
            item.isOverdue = w.RES_SLA_End_Date__c != null && w.RES_SLA_End_Date__c < now;
            result.items.add(item);
        }
        return result;
    }

    // ---------------------------------------------------------------- decisions

    public static DecisionResult submitDecision(Id workItemId, String decision, String comments) {
        DecisionResult out = new DecisionResult();

        String normalized = normalizeDecision(decision);
        if (normalized == null) {
            out.message = 'Decision must be Approve or Reject.';
            return out;
        }
        if (normalized == 'Reject' && String.isBlank(comments)) {
            out.message = 'A comment is required when rejecting.';
            return out;
        }
        if (workItemId == null) {
            out.message = 'No approval work item was provided.';
            return out;
        }

        // Server-side eligibility check: the flow runs in system context, so this is the gate.
        Set<Id> assigneeIds = resolveAssigneeIds(UserInfo.getUserId());
        List<ApprovalWorkItem> eligible = eligibleOverride != null ? eligibleOverride
            : new RES_ApprovalWorkItemDAOLayer().getAssignedWorkItemById(workItemId, assigneeIds);
        if (eligible.isEmpty()) {
            out.message = 'This approval is no longer pending or is not assigned to you. Please refresh.';
            return out;
        }

        try {
            Boolean ok;
            String msg;
            if (flowResultOverride != null) {
                ok = (Boolean) flowResultOverride.get('isSuccess');
                msg = (String) flowResultOverride.get('message');
            } else {
                Flow.Interview interview = Flow.Interview.createInterview(DECISION_FLOW, new Map<String, Object>{
                    'workItemId' => String.valueOf(workItemId),
                    'decision'   => normalized,
                    'comments'   => comments
                });
                interview.start();
                ok = (Boolean) interview.getVariableValue('isSuccess');
                msg = (String) interview.getVariableValue('message');
            }
            out.isSuccess = ok == true;
            out.message = out.isSuccess
                ? (normalized == 'Approve' ? 'Approved successfully.' : 'Rejected successfully.')
                : (String.isBlank(msg) ? 'The decision could not be processed.' : msg);
        } catch (Exception e) {
            out.message = 'The decision could not be processed: ' + e.getMessage();
        }
        return out;
    }

    // ----------------------------------------------------------------- helpers

    @TestVisible
    private static String normalizeDecision(String decision) {
        if (String.isBlank(decision)) {
            return null;
        }
        String d = decision.trim().toLowerCase();
        if (d == 'approve' || d == 'approved') {
            return 'Approve';
        }
        if (d == 'reject' || d == 'rejected') {
            return 'Reject';
        }
        return null;
    }

    /** Record Id key prefix -> sObject; falls back to the objectApiName the page supplied. */
    @TestVisible
    private static String resolveObjectName(Id recordId, String objectApiName) {
        if (recordId != null) {
            return recordId.getSObjectType().getDescribe().getName();
        }
        return String.isBlank(objectApiName) ? null : objectApiName;
    }

    private static String labelFor(String objectName) {
        if (String.isBlank(objectName)) {
            return null;
        }
        Schema.SObjectType t = Schema.getGlobalDescribe().get(objectName);
        return t == null ? objectName : t.getDescribe().getLabelPlural();
    }

    /**
     * User + every public group / queue (nested) + implicit role groups the user belongs to.
     */
    public static Set<Id> resolveAssigneeIds(Id userId) {
        if (assigneeIdsOverride != null) {
            return assigneeIdsOverride;
        }
        Set<Id> all = new Set<Id>{ userId };
        Set<Id> frontier = new Set<Id>{ userId };

        Id roleId = UserInfo.getUserRoleId();
        if (roleId != null) {
            Set<Id> roleChain = new RES_UserRoleDAOLayer().getRoleAndAncestorIds(roleId);
            Set<Id> roleGroups = new RES_GroupDAOLayer().getRoleGroupIds(roleId, roleChain);
            all.addAll(roleGroups);
            frontier.addAll(roleGroups);
        }

        RES_GroupMemberDAOLayer memberDao = new RES_GroupMemberDAOLayer();
        for (Integer depth = 0; depth < MAX_GROUP_DEPTH && !frontier.isEmpty(); depth++) {
            Set<Id> parents = memberDao.getParentGroupIds(frontier);
            parents.removeAll(all);
            all.addAll(parents);
            frontier = parents;
        }
        return all;
    }

    /** Resolves the Name (or object's name field) of each related record, grouped per sObject. */
    private static Map<Id, String> resolveRecordNames(List<ApprovalWorkItem> workItems) {
        Map<String, Set<Id>> idsByObject = new Map<String, Set<Id>>();
        for (ApprovalWorkItem w : workItems) {
            if (w.RelatedRecordId == null || String.isBlank(w.RelatedRecordObjectName)) {
                continue;
            }
            if (!idsByObject.containsKey(w.RelatedRecordObjectName)) {
                idsByObject.put(w.RelatedRecordObjectName, new Set<Id>());
            }
            idsByObject.get(w.RelatedRecordObjectName).add(w.RelatedRecordId);
        }

        Map<Id, String> names = new Map<Id, String>();
        for (String objName : idsByObject.keySet()) {
            try {
                Schema.SObjectType t = Schema.getGlobalDescribe().get(objName);
                if (t == null) {
                    continue;
                }
                String nameField = null;
                for (Schema.SObjectField f : t.getDescribe().fields.getMap().values()) {
                    if (f.getDescribe().isNameField()) {
                        nameField = f.getDescribe().getName();
                        break;
                    }
                }
                if (nameField == null) {
                    continue;
                }
                Set<Id> ids = idsByObject.get(objName);
                String soql = 'SELECT Id, ' + String.escapeSingleQuotes(nameField) + ' FROM ' + String.escapeSingleQuotes(objName) + ' WHERE Id IN :ids';
                for (SObject rec : Database.queryWithBinds(soql, new Map<String, Object>{ 'ids' => ids }, AccessLevel.USER_MODE)) {
                    names.put(rec.Id, String.valueOf(rec.get(nameField)));
                }
            } catch (Exception e) {
                // Name is cosmetic (and may be hidden by FLS/sharing) - never block the list on it.
                System.debug('RES_MyApprovalsService name lookup skipped for ' + objName + ': ' + e.getMessage());
            }
        }
        return names;
    }
}
