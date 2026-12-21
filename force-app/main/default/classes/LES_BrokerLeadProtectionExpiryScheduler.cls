/**
 * @class name   : LES_BrokerLeadProtectionExpiryScheduler
 * @description  : Schedulable wrapper for LES_BrokerLeadProtectionExpiryBatch. Schedule it from Setup > Apex Classes >
 *                 Schedule Apex (e.g. daily). To stop it, abort the job in Setup > Scheduled Jobs.
 */
public with sharing class LES_BrokerLeadProtectionExpiryScheduler implements Schedulable {

    public static final Integer BATCH_SIZE = 200;

    public void execute(SchedulableContext sc) {
        Database.executeBatch(new LES_BrokerLeadProtectionExpiryBatch(), BATCH_SIZE);
    }
}
