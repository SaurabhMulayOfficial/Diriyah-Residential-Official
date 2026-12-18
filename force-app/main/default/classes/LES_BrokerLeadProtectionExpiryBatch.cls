/**
 * @class name   : LES_BrokerLeadProtectionExpiryBatch
 * @description  : Marks Broker (Z05) commercial leasing leads as Protection Status = Inactive once the Protection End Date
 *                 has passed.
 */
public with sharing class LES_BrokerLeadProtectionExpiryBatch implements Database.Batchable<SObject> {

    public static final String STATUS_INACTIVE = 'Inactive';

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return new RES_LeadDAOLayer().getExpiredBrokerProtectionLeadsForBatch();
    }

    public void execute(Database.BatchableContext bc, List<Lead> scope) {
        List<Lead> toUpdate = new List<Lead>();
        for (Lead l : scope) {
            toUpdate.add(new Lead(Id = l.Id, LES_Broker_Lead_Protection_Status__c = STATUS_INACTIVE));
        }
        // Partial success so one bad record (e.g. validation rule) does not fail the whole chunk
        List<Database.SaveResult> results = Database.update(toUpdate, false, AccessLevel.SYSTEM_MODE);
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                System.debug(LoggingLevel.ERROR, 'Broker protection expiry failed for Lead ' + toUpdate[i].Id + ': '
                    + results[i].getErrors()[0].getMessage());
            }
        }
    }

    public void finish(Database.BatchableContext bc) {
        System.debug('LES_BrokerLeadProtectionExpiryBatch finished.');
    }
}
