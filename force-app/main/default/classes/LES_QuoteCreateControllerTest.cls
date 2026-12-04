@isTest
private class LES_QuoteCreateControllerTest {

    @isTest
    static void testBlankDeveloperNameReturnsNull() {
        Test.startTest();
        Id nullResult = LES_QuoteCreateController.getQuoteRecordTypeId(null);
        Id emptyResult = LES_QuoteCreateController.getQuoteRecordTypeId('');
        Id spaceResult = LES_QuoteCreateController.getQuoteRecordTypeId('   ');
        Test.stopTest();

        System.assertEquals(null, nullResult, 'Null developer name should return null');
        System.assertEquals(null, emptyResult, 'Empty developer name should return null');
        System.assertEquals(null, spaceResult, 'Blank developer name should return null');
    }

    @isTest
    static void testUnknownDeveloperNameReturnsNull() {
        Test.startTest();
        Id result = LES_QuoteCreateController.getQuoteRecordTypeId('Non_Existent_RT_XYZ');
        Test.stopTest();

        System.assertEquals(null, result, 'Unknown developer name should return null');
    }

    @isTest
    static void testValidDeveloperNameReturnsRecordTypeId() {
        Map<String, Schema.RecordTypeInfo> rtInfos =
            Schema.SObjectType.Quote.getRecordTypeInfosByDeveloperName();

        Schema.RecordTypeInfo available;
        for (Schema.RecordTypeInfo info : rtInfos.values()) {
            if (info.isAvailable()) {
                available = info;
                break;
            }
        }

        Test.startTest();
        if (available != null) {
            Id result = LES_QuoteCreateController.getQuoteRecordTypeId(available.getDeveloperName());
            System.assertEquals(available.getRecordTypeId(), result, 'Should return the matching record type Id');
        }
        Test.stopTest();
    }

    @isTest
    static void testUnavailableRecordTypeReturnsNull() {
        Map<String, Schema.RecordTypeInfo> rtInfos =
            Schema.SObjectType.Quote.getRecordTypeInfosByDeveloperName();

        Schema.RecordTypeInfo unavailable;
        for (Schema.RecordTypeInfo info : rtInfos.values()) {
            if (!info.isAvailable()) {
                unavailable = info;
                break;
            }
        }

        Test.startTest();
        if (unavailable != null) {
            Id result = LES_QuoteCreateController.getQuoteRecordTypeId(unavailable.getDeveloperName());
            System.assertEquals(null, result, 'Unavailable record type should return null');
        }
        Test.stopTest();
    }
}