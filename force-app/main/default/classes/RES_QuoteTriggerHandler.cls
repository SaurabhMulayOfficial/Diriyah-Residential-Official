// DIR-2233: re-shipped with the Quote validity release so every org gets the full set (PR #1092 never deployed).
/**
 * This is Quote Trigger Handler class. Call your service/Utility class methods from here. And implement the logic in those classes.
 */

public with sharing class RES_QuoteTriggerHandler extends RES_BaseTriggerHandler {

    protected override void beforeInsert() {
        LES_QuoteValidityService.applyValidity((List<Quote>) Trigger.new, null);
    }

    protected override void beforeUpdate() {
        LES_QuoteValidityService.applyValidity((List<Quote>) Trigger.new, (Map<Id, Quote>) Trigger.oldMap);
        RES_QuoteCustomerApprovedLockHandler.enforceLock((List<Quote>) Trigger.new, (Map<Id, Quote>) Trigger.oldMap);
    }
}