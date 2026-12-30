@isTest
private class LES_BrokerLeadProtectionExpiryTest {

    private static Lead makeLead(String name, String source, String status, Date endDate) {
        Id rt = Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().get('LES_Government_Commercial_Leasing').getRecordTypeId();
        return new Lead(LastName = name, Company = name, RecordTypeId = rt, LeadSource = source,
                        Email = name.toLowerCase() + '@brokerexpirytest.com',
                        LES_Broker_Lead_Protection_Status__c = status, LES_Protection_End_Date__c = endDate);
    }

    private static void insertLeads(List<Lead> leads) {
        insert leads;
        update leads;
    }

    private static String statusOf(String name) {
        return [SELECT LES_Broker_Lead_Protection_Status__c FROM Lead WHERE LastName = :name].LES_Broker_Lead_Protection_Status__c;
    }

    @isTest
    static void expiresOnlyEligibleLeads() {
        insertLeads(new List<Lead>{
            makeLead('Expired', 'Z05', 'Active', Date.today().addDays(-1)),
            makeLead('EndsToday', 'Z05', 'Active', Date.today()),
            makeLead('Future', 'Z05', 'Active', Date.today().addDays(5)),
            makeLead('NotBroker', 'Z02', 'Active', Date.today().addDays(-3)),
            makeLead('AlreadyInactive', 'Z05', 'Inactive', Date.today().addDays(-3))
        });
        Test.startTest();
        Database.executeBatch(new LES_BrokerLeadProtectionExpiryBatch(), 200);
        Test.stopTest();

        System.assertEquals('Inactive', statusOf('Expired'));
        System.assertEquals('Active', statusOf('EndsToday'), 'Expires the day after the end date');
        System.assertEquals('Active', statusOf('Future'));
        System.assertEquals('Active', statusOf('NotBroker'));
    }

    @isTest
    static void bulkExpiry() {
        List<Lead> leads = new List<Lead>();
        for (Integer i = 0; i < 205; i++) {
            leads.add(makeLead('Bulk' + i, 'Z05', 'Active', Date.today().addDays(-2)));
        }
        insertLeads(leads);
        Test.startTest();
        Database.executeBatch(new LES_BrokerLeadProtectionExpiryBatch(), 250);
        Test.stopTest();
        System.assertEquals(205, [SELECT COUNT() FROM Lead WHERE LES_Broker_Lead_Protection_Status__c = 'Inactive']);
    }

    @isTest
    static void schedulerRunsBatch() {
        insertLeads(new List<Lead>{ makeLead('Sched', 'Z05', 'Active', Date.today().addDays(-1)) });
        Test.startTest();
        new LES_BrokerLeadProtectionExpiryScheduler().execute(null);
        Test.stopTest();
        System.assertEquals('Inactive', statusOf('Sched'));
    }

    @isTest
    static void schedulerCanBeScheduled() {
        Test.startTest();
        Id jobId = System.schedule('LES Broker Expiry Test', '0 0 1 * * ?', new LES_BrokerLeadProtectionExpiryScheduler());
        Test.stopTest();
        System.assertNotEquals(null, jobId);
    }
}
