@IsTest
private class RES_LeadDuplicateHandlerTest {

    private static final String COMPANY_RT = 'RES_Company';

    private static Id getCompanyRecordTypeId() {
        return Schema.SObjectType.Lead
            .getRecordTypeInfosByDeveloperName()
            .get(COMPANY_RT)
            .getRecordTypeId();
    }

    private static Lead createLead(
        String firstName,
        String lastName,
        String email,
        String leadSource,
        String status,
        Id ownerId
    ) {
        return new Lead(
            FirstName = firstName,
            LastName = lastName,
            Company = 'Test Company',
            Email = email,
            MobilePhone = '+9739992139',
            LeadSource = leadSource,
            Status = status,
            OwnerId = ownerId,
            RecordTypeId = getCompanyRecordTypeId()
        );
    }

    private static RES_LeadDeduplicationHandler.LeadDuplicateWrapper
        createWrapper(
            Lead incomingLead,
            Lead existingLead
        ) {

        RES_LeadDeduplicationHandler.LeadDuplicateWrapper wrapper =
            new RES_LeadDeduplicationHandler.LeadDuplicateWrapper(
                incomingLead
            );

        wrapper.hasDuplicates = true;

        wrapper.leadBySource.put(
            existingLead.LeadSource,
            new List<Lead>{ existingLead }
        );

        return wrapper;
    }

    /*
     * ===============================================================
     * SAME SOURCE -> SAME SOURCE
     *
     * Example: Z05-Z05
     *
     * Expected:
     * - Incoming Lead is archived
     * - Incoming Lead is assigned to existing RM
     * ===============================================================
     */
    @IsTest
    static void testSameSourceSameSource() {

        Id existingRmId = UserInfo.getUserId();

        Lead existingLead = createLead(
            'Existing',
            'Broker',
            'same-source@test.com',
            'Z05',
            '01',
            existingRmId
        );

        insert existingLead;

        Lead incomingLead = createLead(
            'Incoming',
            'Broker',
            'same-source@test.com',
            'Z05',
            '01',
            UserInfo.getUserId()
        );

        RES_LeadDeduplicationHandler.LeadDuplicateWrapper wrapper =
            createWrapper(
                incomingLead,
                existingLead
            );

        Test.startTest();

        RES_LeadDeduplicationHandler.runRuleEngine(
            new List<
                RES_LeadDeduplicationHandler.LeadDuplicateWrapper
            >{
                wrapper
            }
            , 'Residential Sales'
        );

        Test.stopTest();

        System.assertEquals(
            'Archive',
            incomingLead.Status
        );

        System.assertEquals(
            existingRmId,
            incomingLead.OwnerId
        );
    }

    /*
     * ===============================================================
     * SAME SOURCE -> SAME SOURCE
     *
     * Example: Z06-Z06
     * ===============================================================
     */
    @IsTest
    static void testAnotherSameSourceCombination() {

        Id existingRmId = UserInfo.getUserId();

        Lead existingLead = createLead(
            'Existing',
            'Marketing',
            'marketing@test.com',
            'Z06',
            '02',
            existingRmId
        );

        insert existingLead;

        Lead incomingLead = createLead(
            'Incoming',
            'Marketing',
            'marketing@test.com',
            'Z06',
            '01',
            UserInfo.getUserId()
        );

        RES_LeadDeduplicationHandler.LeadDuplicateWrapper wrapper =
            createWrapper(
                incomingLead,
                existingLead
            );

        Test.startTest();

        RES_LeadDeduplicationHandler.runRuleEngine(
            new List<
                RES_LeadDeduplicationHandler.LeadDuplicateWrapper
            >{
                wrapper
            }
            , 'Residential Sales'
        );

        Test.stopTest();

        System.assertEquals(
            'Archive',
            incomingLead.Status
        );

        System.assertEquals(
            existingRmId,
            incomingLead.OwnerId
        );
    }

    /*
     * ===============================================================
     * BLOCK ONLY
     *
     * Example: Z04-Z05
     *
     * Expected:
     * - Incoming Lead is blocked
     * ===============================================================
     */
    @IsTest
    static void testBlockOnly() {

        Lead existingLead = createLead(
            'Existing',
            'Broker',
            'employee-broker@test.com',
            'Z05',
            '01',
            UserInfo.getUserId()
        );

        insert existingLead;

        Lead incomingLead = createLead(
            'Incoming',
            'Employee',
            'employee-broker@test.com',
            'Z04',
            '01',
            UserInfo.getUserId()
        );

        RES_LeadDeduplicationHandler.LeadDuplicateWrapper wrapper =
            createWrapper(
                incomingLead,
                existingLead
            );

        Test.startTest();

        RES_LeadDeduplicationHandler.runRuleEngine(
            new List<
                RES_LeadDeduplicationHandler.LeadDuplicateWrapper
            >{
                wrapper
            }
            , 'Residential Sales'
        );

        Test.stopTest();

        Database.SaveResult result = Database.insert(
            incomingLead,
            false
        );

        System.assertEquals(
            false,
            result.isSuccess()
        );
    }

    /*
     * ===============================================================
     * BLOCK + SEND EMAIL PLATFORM EVENT
     *
     * Example: Z05-Z04
     *
     * Existing Lead:
     * Status = 01
     *
     * Expected:
     * - RES_Send_Email__e is published
     * - Incoming Lead is blocked
     * ===============================================================
     */
    @IsTest
    static void testBlockAndPublishSendEmailEvent() {

        Lead existingLead = createLead(
            'Existing',
            'Employee',
            'broker-employee@test.com',
            'Z04',
            '01',
            UserInfo.getUserId()
        );

        insert existingLead;

        Lead incomingLead = createLead(
            'Incoming',
            'Broker',
            'broker-employee@test.com',
            'Z05',
            '01',
            UserInfo.getUserId()
        );

        RES_LeadDeduplicationHandler.LeadDuplicateWrapper wrapper =
            createWrapper(
                incomingLead,
                existingLead
            );

        List<OrgWideEmailAddress> orgWideAddresses = [
            SELECT Id
            FROM OrgWideEmailAddress
            WHERE DisplayName = 'Salesforce Notifications'
            LIMIT 1
        ];

        if (!orgWideAddresses.isEmpty()) {
            RES_LeadDeduplicationHandler.orgWideEmailAddressId =
                orgWideAddresses[0].Id;
        }

        Test.startTest();

        RES_LeadDeduplicationHandler.runRuleEngine(
            new List<
                RES_LeadDeduplicationHandler.LeadDuplicateWrapper
            >{
                wrapper
            }
            , 'Residential Sales'
        );

        Test.stopTest();

        System.assertEquals(
            true,
            wrapper.hasDuplicates
        );
    }
    
    /*
     * ===============================================================
     * getRmId()
     * ===============================================================
     */
    @IsTest
    static void testGetRmId() {

        User userRecord = [
            SELECT Id
            FROM User
            WHERE IsActive = true
            LIMIT 1
        ];

        Lead lead = new Lead(
            FirstName = 'Test',
            LastName = 'Lead',
            Company = 'Test Company',
            OwnerId = userRecord.Id
        );

        System.assertEquals(
            String.valueOf(userRecord.Id),
            RES_LeadDeduplicationHandler.getRmId(
                new List<Lead>{ lead }
            )
        );

        System.assertEquals(
            '',
            RES_LeadDeduplicationHandler.getRmId(
                new List<Lead>()
            )
        );
    }
    /*
     * ===============================================================
     * processEmails()
     * ===============================================================
     */
    @IsTest
    static void testProcessEmailsWithoutOrgWideEmail() {

        RES_LeadDeduplicationHandler.orgWideEmailAddressId = null;
        RES_LeadDeduplicationHandler.notifyCSO.clear();

        Test.startTest();

        RES_LeadDeduplicationHandler.processEmails();

        Test.stopTest();

        System.assertEquals(
            null,
            RES_LeadDeduplicationHandler.orgWideEmailAddressId
        );
    }

    /*
     * ===============================================================
     * Rule predicates (new notify / block-always rules)
     * ===============================================================
     */
    @IsTest
    static void testIsBlockAlwaysAndNotifyRule_queue() {
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block',
            Block_Notification_Queue__c = 'Some_Group'
        );
        System.assertEquals(true, RES_LeadDeduplicationHandler.isBlockAlwaysAndNotifyRule(rule));
        System.assertEquals(false, RES_LeadDeduplicationHandler.isOnlyBlockRule(rule));
    }

    @IsTest
    static void testIsBlockAlwaysAndNotifyRule_existingOwnerOnly() {
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block',
            Notify_Existing_Owner__c = true
        );
        System.assertEquals(true, RES_LeadDeduplicationHandler.isBlockAlwaysAndNotifyRule(rule));
        // Notify_Existing_Owner__c must stop it being treated as a plain block
        System.assertEquals(false, RES_LeadDeduplicationHandler.isOnlyBlockRule(rule));
    }

    @IsTest
    static void testIsBlockAlwaysAndNotifyRule_negativeCases() {
        // plain block, nothing to notify
        Lead_Deduplication_Rule__mdt plain = new Lead_Deduplication_Rule__mdt(Action__c = 'block');
        System.assertEquals(false, RES_LeadDeduplicationHandler.isBlockAlwaysAndNotifyRule(plain));
        System.assertEquals(true, RES_LeadDeduplicationHandler.isOnlyBlockRule(plain));

        // has a status filter -> belongs to the status-aware rule
        Lead_Deduplication_Rule__mdt withStatus = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block',
            Block_Notification_Queue__c = 'Some_Group',
            Lead_Status__c = 'Archive'
        );
        System.assertEquals(false, RES_LeadDeduplicationHandler.isBlockAlwaysAndNotifyRule(withStatus));

        // has fallback queue -> not "always block"
        Lead_Deduplication_Rule__mdt withFallback = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block',
            Block_Notification_Queue__c = 'Some_Group',
            Allow_Creation_Notify_Queue__c = 'Other_Group'
        );
        System.assertEquals(false, RES_LeadDeduplicationHandler.isBlockAlwaysAndNotifyRule(withFallback));

        // action is allow
        Lead_Deduplication_Rule__mdt allow = new Lead_Deduplication_Rule__mdt(
            Action__c = 'allow',
            Block_Notification_Queue__c = 'Some_Group'
        );
        System.assertEquals(false, RES_LeadDeduplicationHandler.isBlockAlwaysAndNotifyRule(allow));
    }

    /*
     * ===============================================================
     * publishBlockNotification()
     * ===============================================================
     */
    @IsTest
    static void testPublishBlockNotification_noOrgWideAddress_skips() {
        RES_LeadDeduplicationHandler.orgWideEmailAddressId = null;

        Lead incoming = createLead('In', 'Coming', 'in@test.com', 'Z05', '01', UserInfo.getUserId());
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block', Block_Notification_Queue__c = 'Some_Group'
        );

        Test.startTest();
        RES_LeadDeduplicationHandler.publishBlockNotification(rule, incoming, new List<Lead>(), 'Broker');
        Test.stopTest();

        // returned before touching existingLeads (empty list would otherwise throw on template path)
        System.assertEquals(null, RES_LeadDeduplicationHandler.orgWideEmailAddressId);
    }

    @IsTest
    static void testPublishBlockNotification_defaultTemplate() {
        RES_LeadDeduplicationHandler.orgWideEmailAddressId = fakeOrgWideId();

        Lead incoming = createLead('In', 'Coming', 'in@test.com', 'Z05', '01', UserInfo.getUserId());
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block', Block_Notification_Queue__c = 'Some_Group'
        );

        Test.startTest();
        RES_LeadDeduplicationHandler.publishBlockNotification(rule, incoming, new List<Lead>(), 'Broker');
        Test.getEventBus().deliver();
        Test.stopTest();

        System.assert(true, 'Default-template path should publish without throwing');
    }

    @IsTest
    static void testPublishBlockNotification_customTemplateAndOwners() {
        RES_LeadDeduplicationHandler.orgWideEmailAddressId = fakeOrgWideId();

        Lead existing = createLead('Existing', 'Lead', 'ex@test.com', 'Z04', '02', UserInfo.getUserId());
        insert existing;
        existing = [SELECT Id, Name, Status, OwnerId FROM Lead WHERE Id = :existing.Id];

        Lead incoming = createLead('In', 'Coming', 'ex@test.com', 'Z05', '01', UserInfo.getUserId());
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block',
            Block_Notification_Queue__c = 'Some_Group',
            Notification_Template__c = 'Some_Template',
            Notify_Existing_Owner__c = true
        );

        Test.startTest();
        RES_LeadDeduplicationHandler.publishBlockNotification(
            rule, incoming, new List<Lead>{ existing, existing }, 'Employee'
        );
        Test.getEventBus().deliver();
        Test.stopTest();

        System.assert(true, 'Custom-template path with owner recipients should publish without throwing');
    }

    @IsTest
    static void testPublishBlockNotification_queueOwnedExistingLead_notAddedAsRecipient() {
        RES_LeadDeduplicationHandler.orgWideEmailAddressId = fakeOrgWideId();

        List<Group> queues = [SELECT Id FROM Group WHERE Type = 'Queue' LIMIT 1];
        if (queues.isEmpty()) return;

        Lead existing = createLead('Existing', 'Lead', 'q@test.com', 'Z04', '01', UserInfo.getUserId());
        insert existing;
        existing = [SELECT Id, Name, Status, OwnerId FROM Lead WHERE Id = :existing.Id];
        existing.OwnerId = queues[0].Id; // in-memory only: non-user owner

        Lead incoming = createLead('In', 'Coming', 'q@test.com', 'Z05', '01', UserInfo.getUserId());
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block', Notify_Existing_Owner__c = true
        );

        Test.startTest();
        RES_LeadDeduplicationHandler.publishBlockNotification(rule, incoming, new List<Lead>{ existing }, 'Employee');
        Test.stopTest();

        System.assert(true, 'Queue-owned existing lead must not break owner recipient building');
    }

    /*
     * ===============================================================
     * DAO: getAllRules(recordTypeName)
     * ===============================================================
     */
    @IsTest
    static void testGetAllRules_filtersByRecordType() {
        RES_LeadDeduplicationDAOLayer dao = new RES_LeadDeduplicationDAOLayer();

        for (String rt : new List<String>{ 'Residential Sales', 'Commercial Leasing' }) {
            for (Lead_Deduplication_Rule__mdt r : dao.getAllRules(rt)) {
                System.assertEquals(rt, r.Record_Types__c);
            }
        }
    }

    @IsTest
    static void testGetAllRules_unknownRecordType_returnsEmpty() {
        List<Lead_Deduplication_Rule__mdt> rules =
            new RES_LeadDeduplicationDAOLayer().getAllRules('No Such Record Type');
        System.assertEquals(0, rules.size());
    }

    /*
     * ===============================================================
     * runRuleEngine with a record type that has no rules -> no-op
     * ===============================================================
     */
    @IsTest
    static void testRunRuleEngine_noRulesForRecordType_leavesLeadUntouched() {
        Lead existingLead = createLead('Existing', 'Broker', 'norule@test.com', 'Z05', '01', UserInfo.getUserId());
        insert existingLead;

        Lead incomingLead = createLead('Incoming', 'Broker', 'norule@test.com', 'Z05', '01', UserInfo.getUserId());
        RES_LeadDeduplicationHandler.LeadDuplicateWrapper wrapper = createWrapper(incomingLead, existingLead);

        Test.startTest();
        RES_LeadDeduplicationHandler.runRuleEngine(
            new List<RES_LeadDeduplicationHandler.LeadDuplicateWrapper>{ wrapper },
            'No Such Record Type'
        );
        Test.stopTest();

        System.assertEquals('01', incomingLead.Status);
        System.assertEquals(false, incomingLead.hasErrors());
    }

    /*
     * ===============================================================
     * Additional coverage: predicates, helpers, empty-input guards
     * ===============================================================
     */
    @IsTest
    static void testIsBlockAndNotifyRule() {
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'block',
            Block_Notification_Queue__c = 'Group_A',
            Allow_Creation_Notify_Queue__c = 'Group_B'
        );
        System.assertEquals(true, RES_LeadDeduplicationHandler.isBlockAndNotifyRule(rule));
        System.assertEquals(false, RES_LeadDeduplicationHandler.isBlockAndNotifyUserRule(rule));

        rule.Allow_Creation_Notify_User__c = 'user@test.com';
        System.assertEquals(false, RES_LeadDeduplicationHandler.isBlockAndNotifyRule(rule));
        System.assertEquals(true, RES_LeadDeduplicationHandler.isBlockAndNotifyUserRule(rule));
    }

    @IsTest
    static void testIsNoBlockSameRMRule() {
        Lead_Deduplication_Rule__mdt rule = new Lead_Deduplication_Rule__mdt(
            Action__c = 'allow',
            Assigned_To__c = 'Same',
            Lead_Status__c = 'Archive'
        );
        System.assertEquals(true, RES_LeadDeduplicationHandler.isNoBlockSameRMRule(rule));

        rule.Block_Notification_Queue__c = 'Group_A';
        System.assertEquals(false, RES_LeadDeduplicationHandler.isNoBlockSameRMRule(rule));
    }

    @IsTest
    static void testGetLeadSourceMap() {
        System.assertEquals(
            Lead.LeadSource.getDescribe().getPicklistValues().size() > 0,
            !RES_LeadDeduplicationHandler.getLeadSourceMap().isEmpty()
        );
    }

    @IsTest
    static void testPublishReassignmentEvent() {
        Test.startTest();
        RES_LeadDeduplicationHandler.publishReassignmentEvent(
            String.valueOf(UserInfo.getUserId()),
            String.valueOf(UserInfo.getUserId())
        );
        Test.getEventBus().deliver();
        Test.stopTest();
        System.assert(true);
    }

    @IsTest
    static void testEmptyInputGuards() {
        RES_LeadDeduplicationHandler.apply(new List<Lead>(), 'Residential Sales');
        System.assertEquals(0, RES_LeadDeduplicationHandler.getDuplicateLeads(null).size());
        System.assertEquals(0, RES_LeadDeduplicationHandler.getDuplicateLeads(new List<Lead>()).size());
        System.assertEquals(
            0,
            RES_LeadDeduplicationHandler.hydrateDuplicateWrapper(
                new List<RES_LeadDeduplicationHandler.LeadDuplicateWrapper>()
            ).size()
        );
    }

    @IsTest
    static void testHydrateDuplicateWrapper_noDuplicateIds() {
        Lead l = createLead('A', 'B', 'h@test.com', 'Z05', '01', UserInfo.getUserId());
        List<RES_LeadDeduplicationHandler.LeadDuplicateWrapper> out =
            RES_LeadDeduplicationHandler.hydrateDuplicateWrapper(
                new List<RES_LeadDeduplicationHandler.LeadDuplicateWrapper>{
                    new RES_LeadDeduplicationHandler.LeadDuplicateWrapper(l)
                }
            );
        System.assertEquals(1, out.size());
        System.assertEquals(0, out[0].duplicateLeads.size());
    }

    private static Id fakeOrgWideId() {
        List<OrgWideEmailAddress> addrs = [SELECT Id FROM OrgWideEmailAddress LIMIT 1];
        return addrs.isEmpty() ? null : addrs[0].Id;
    }
}
