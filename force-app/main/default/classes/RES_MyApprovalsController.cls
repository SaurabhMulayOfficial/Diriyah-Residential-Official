/**
 * Class Name   : RES_MyApprovalsController
 * Description  : LWC controller for the generic "My Approvals" component (resMyApprovals).
 *
 * Framework Rule:
 *      - No SOQL.
 *      - No DML.
 *      - No business logic.
 *      - Delegates to RES_MyApprovalsService.
 */
public with sharing class RES_MyApprovalsController {

    @TestVisible private static Boolean forceExceptionForTests = false;

    @AuraEnabled
    public static RES_MyApprovalsService.ApprovalResult getMyApprovals(Id recordId, String objectApiName, String scope) {
        try {
            if (forceExceptionForTests) { throw new IllegalArgumentException('forced'); }
            return RES_MyApprovalsService.getMyApprovals(recordId, objectApiName, scope);
        } catch (Exception ex) {
            throw createAuraException(ex);
        }
    }

    @AuraEnabled
    public static RES_MyApprovalsService.DecisionResult submitDecision(Id workItemId, String decision, String comments) {
        try {
            if (forceExceptionForTests) { throw new IllegalArgumentException('forced'); }
            return RES_MyApprovalsService.submitDecision(workItemId, decision, comments);
        } catch (Exception ex) {
            throw createAuraException(ex);
        }
    }

    @AuraEnabled
    public static RES_MyApprovalsService.PickerConfig getPickerConfig() {
        try {
            if (forceExceptionForTests) { throw new IllegalArgumentException('forced'); }
            return RES_MyApprovalsService.getPickerConfig();
        } catch (Exception ex) {
            throw createAuraException(ex);
        }
    }

    @AuraEnabled
    public static RES_MyApprovalsService.BulkDecisionResult submitBulkDecision(List<Id> workItemIds, String decision, String comments) {
        try {
            if (forceExceptionForTests) { throw new IllegalArgumentException('forced'); }
            return RES_MyApprovalsService.submitBulkDecision(workItemIds, decision, comments);
        } catch (Exception ex) {
            throw createAuraException(ex);
        }
    }

    private static AuraHandledException createAuraException(Exception ex) {
        AuraHandledException aex = new AuraHandledException(ex.getMessage());
        aex.setMessage(ex.getMessage());
        return aex;
    }
}
