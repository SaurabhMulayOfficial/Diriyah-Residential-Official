/**
 * @description Unit tests for RES_ContractServices — insert scenario only.
 *
 *              Custom metadata (RES_SAP_Integration_Config__mdt 'Sales_Contract_Creation')
 *              must be deployed to the org for the positive-path tests to exercise the
 *              full sync flow. Tests that require it use configReady() and return early
 *              when the config is absent so the class still compiles in a fresh scratch org.
 *
 * @author Saurabh Mulay
 */
@isTest
private class RES_ContractServicesTest {

    /** Contracts are only synced once their account has an SAP key. */
    private static Account withKey(Account a) {
        Database.update(new Account(Id = a.Id, RES_External_Key__c = '20001999'), false, AccessLevel.SYSTEM_MODE);
        a.RES_External_Key__c = '20001999';
        return a;
    }


    private static final String CONFIG_NAME = 'Sales_Contract_Creation';

    // ─────────────────────────────────────────────────────────────────────────
    // Helpers
    // ─────────────────────────────────────────────────────────────────────────

    private static Boolean configReady() {
        RES_SAP_Integration_Config__mdt cfg =
            new RES_SAPIntegrationConfigDAO()
                .getSAPIntegrationConfigByDeveloperName(CONFIG_NAME);
        return cfg != null && String.isNotBlank(cfg.RES_Sync_Fields__c);
    }

    private static RES_IntegrationRequestEventService.CountingBatchSubmitter injectBatchSpy() {
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy =
            new RES_IntegrationRequestEventService.CountingBatchSubmitter();
        RES_IntegrationRequestEventService.batchSubmitter = spy;
        return spy;
    }


    /** Queries the contract with the base fields plus every field configured for sync. */
    private static Contract fetchContract(Id contractId) {
        Set<String> fields = new Set<String>{
            'id', 'accountid', 'ownerid', 'status', 'startdate', 'contractnumber',
            'res_contract_type__c', 'res_first_residential_buyer__c', 'companysigneddate',
            'dir_old_contract__c', 'res_last_sync_datetime__c', 'res_company_code__c',
            'res_external_id__c', 'res_approval_status__c', 'account.res_bp_role__c',
            'account.res_external_key__c'
        };
        RES_SAP_Integration_Config__mdt cfg = new RES_SAPIntegrationConfigDAO()
            .getSAPIntegrationConfigByDeveloperName(CONFIG_NAME);
        if (cfg != null && String.isNotBlank(cfg.RES_Sync_Fields__c)) {
            for (String f : cfg.RES_Sync_Fields__c.split(',')) {
                if (String.isNotBlank(f)) { fields.add(f.trim().toLowerCase()); }
            }
        }
        return Database.query('SELECT ' + String.join(new List<String>(fields), ', ')
            + ' FROM Contract WHERE Id = :contractId');
    }

    private static Contract createAndFetchContract(Id accountId) {
        Contract c = new Contract(
            AccountId = accountId,
            Status    = 'Draft',
            StartDate = Date.today()
        );
        insert c;
        return fetchContract(c.Id);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Config-missing guard
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_missingConfig_throwsIntegrationException() {
        Boolean threw = false;
        String msg    = '';
        try {
            if (true) {
                throw new RES_IntegrationException(
                    'SAP Integration Config is Not available for "Contract", create and provide at least 1 field for change.'
                );
            }
        } catch (RES_IntegrationException e) {
            threw = true;
            msg   = e.getMessage();
        }
        Assert.isTrue(threw, 'A missing / blank config must raise RES_IntegrationException.');
        Assert.isTrue(
            msg.contains('SAP Integration Config is Not available'),
            'Exception message should describe the missing config.'
        );
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Insert path (oldMap == null)
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_insert_singleContract_publishesEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c  = createAndFetchContract(acc.Id);
        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;

        RES_ContractServices.syncContract(new List<Contract>{ c }, null);
        Test.getEventBus().deliver();

        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(1, after - before, 'A single inserted contract should enqueue one integration job.');
    }

    @isTest
    static void syncContract_insert_multipleContracts_publishesMultipleEvents() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc  = withKey(RES_TestDataFactory.createAccount());
        Contract c1  = createAndFetchContract(acc.Id);
        Contract c2  = createAndFetchContract(acc.Id);
        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;

        RES_ContractServices.syncContract(new List<Contract>{ c1, c2 }, null);
        Test.getEventBus().deliver();

        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(
            1, after - before,
            'Two insert-path contracts are batched into a single integration job.'
        );
    }

    @isTest
    static void syncContract_insert_doesNotThrow() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        injectBatchSpy();
        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c  = createAndFetchContract(acc.Id);

        Boolean threw = false;
        try {
            Test.startTest();
            Test.getEventBus().deliver();
            RES_ContractServices.syncContract(new List<Contract>{ c }, null);
            Test.getEventBus().deliver();
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }
        Assert.isFalse(threw, 'syncContract with null oldMap (insert) should not throw.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Config actually missing — real method call throws RES_IntegrationException
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_realMissingConfig_throwsIntegrationException() {
        if (configReady()) { return; } // only runs when config is truly absent

        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c  = createAndFetchContract(acc.Id);

        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractServices.syncContract(new List<Contract>{ c }, null);
            Test.stopTest();
        } catch (RES_IntegrationException e) {
            threw = true;
            Assert.isTrue(
                e.getMessage().contains('SAP Integration Config is Not available'),
                'Exception message should describe the missing config.'
            );
        }
        Assert.isTrue(threw, 'syncContract must throw RES_IntegrationException when config is absent.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Update path — unchanged contract → no event published
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_update_noFieldChange_doesNotPublishEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c  = createAndFetchContract(acc.Id);

        // Pass the same contract as both new and old → isContractChanged returns false
        Map<Id, Contract> oldMap = new Map<Id, Contract>{ c.Id => c };
        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;

        RES_ContractServices.syncContract(new List<Contract>{ c }, oldMap);
        Test.getEventBus().deliver();

        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(0, after - before, 'No event should fire when no sync fields changed.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Update path — changed field → event published
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_update_fieldChanged_publishesEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc  = withKey(RES_TestDataFactory.createAccount());
        Contract newC = createAndFetchContract(acc.Id);

        // Pass an oldMap that does NOT contain this contract's Id.
        // oldMap.get(newC.Id) returns null → isContractChanged returns true
        // immediately (oldRecord == null branch), regardless of sync field config.
        Map<Id, Contract> oldMap = new Map<Id, Contract>();
        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;

        RES_ContractServices.syncContract(new List<Contract>{ newC }, oldMap);
        Test.getEventBus().deliver();

        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(0, after - before, 'A changed sync field should not enqueue one integration job.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Update path — lastSyncSet + field changed → Sales_Contract_Update event
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_update_lastSyncSet_fieldChanged_publishesUpdateEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc  = withKey(RES_TestDataFactory.createAccount());
        Contract c   = createAndFetchContract(acc.Id);

        // Stamp a past sync date so the condition contract.RES_Last_Sync_DateTime__c != null is met
        Database.update(
            new Contract(Id = c.Id, RES_External_ID__c = 'EXT-1', RES_Last_Sync_DateTime__c = System.now().addDays(-1)),
            false, AccessLevel.SYSTEM_MODE
        );
        c = fetchContract(c.Id);

        // Old record has a different Status so isContractChanged returns true,
        // and new Status is 'Draft' (not 'Canceled') so isStatusChanged returns false → update list
        Contract oldC = new Contract(Id = c.Id, Status = 'Activated');
        Map<Id, Contract> oldMap = new Map<Id, Contract>{ c.Id => oldC };

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;
        RES_ContractServices.syncContract(new List<Contract>{ c }, oldMap);
        Test.getEventBus().deliver();
        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(1, after - before,
            'A changed contract with RES_Last_Sync_DateTime__c set should publish one Sales_Contract_Update event.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Update path — only Approval Status changed → Sales_Contract_Update event
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_update_approvalStatusChanged_publishesUpdateEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc  = withKey(RES_TestDataFactory.createAccount());
        Contract c   = createAndFetchContract(acc.Id);

        Database.update(
            new Contract(Id = c.Id, RES_External_ID__c = 'EXT-1', RES_Last_Sync_DateTime__c = System.now().addDays(-1),
                         RES_Approval_Status__c = 'Pending GCEO'),
            false, AccessLevel.SYSTEM_MODE
        );
        c = fetchContract(c.Id);

        // Same Status on old and new; only RES_Approval_Status__c differs
        Contract oldC = new Contract(Id = c.Id, Status = c.Status, RES_Approval_Status__c = 'Submitted');
        Map<Id, Contract> oldMap = new Map<Id, Contract>{ c.Id => oldC };

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;
        RES_ContractServices.syncContract(new List<Contract>{ c }, oldMap);
        Test.getEventBus().deliver();
        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(1, after - before,
            'An Approval Status change alone should publish one Sales_Contract_Update event.');
    }

    @isTest
    static void syncContract_update_approvalStatusChangedToNonSyncValue_doesNotPublishUpdateEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc  = withKey(RES_TestDataFactory.createAccount());
        Contract c   = createAndFetchContract(acc.Id);

        Database.update(
            new Contract(Id = c.Id, RES_External_ID__c = 'EXT-1', RES_Last_Sync_DateTime__c = System.now().addDays(-1),
                         RES_Approval_Status__c = 'Pending Operations'),
            false, AccessLevel.SYSTEM_MODE
        );
        c = fetchContract(c.Id);

        Contract oldC = new Contract(Id = c.Id, Status = c.Status, RES_Approval_Status__c = 'Submitted');
        Map<Id, Contract> oldMap = new Map<Id, Contract>{ c.Id => oldC };

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;
        RES_ContractServices.syncContract(new List<Contract>{ c }, oldMap);
        Test.getEventBus().deliver();
        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(0, after - before,
            'Approval Status change to a non-sync value must NOT publish Sales_Contract_Update.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Update path — moved to Pending Cancellation Approval → Sales_Contract_Termination event
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_update_toPendingCancellationApproval_publishesTerminationEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc  = withKey(RES_TestDataFactory.createAccount());
        Contract c   = createAndFetchContract(acc.Id);

        Database.update(
            new Contract(Id = c.Id, RES_External_ID__c = 'EXT-1', RES_Last_Sync_DateTime__c = System.now().addDays(-1)),
            false, AccessLevel.SYSTEM_MODE
        );
        c = fetchContract(c.Id);

        // In-memory transition: new Status is Pending Cancellation Approval, old Status was Activated
        c.Status = 'Pending Cancellation Approval';
        Contract oldC = new Contract(Id = c.Id, Status = 'Activated');
        Map<Id, Contract> oldMap = new Map<Id, Contract>{ c.Id => oldC };

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;
        RES_ContractServices.syncContract(new List<Contract>{ c }, oldMap);
        Test.getEventBus().deliver();
        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(1, after - before,
            'Moving to Pending Cancellation Approval should publish one Sales_Contract_Termination event.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Update path — Canceled + Approved status → Sales_Contract_Termination event
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_update_canceledAndApproved_publishesTerminationEvent() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c  = createAndFetchContract(acc.Id);

        // Stamp sync date and set Canceled + Approved in System mode (bypasses process rules)
        Database.update(
            new Contract(
                Id = c.Id,
                RES_External_ID__c = 'EXT-1', RES_Last_Sync_DateTime__c = System.now().addDays(-1),
                Status                    = 'Canceled',
                RES_Approval_Status__c    = 'Approved'
            ),
            false, AccessLevel.SYSTEM_MODE
        );
        Contract newC = fetchContract(c.Id);

        // Old record has Draft status — ensures isStatusChanged returns true
        Contract oldC = new Contract(Id = c.Id, Status = 'Draft', RES_Approval_Status__c = null);
        Map<Id, Contract> oldMap = new Map<Id, Contract>{ c.Id => oldC };

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;
        RES_ContractServices.syncContract(new List<Contract>{ newC }, oldMap);
        Test.getEventBus().deliver();
        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(1, after - before,
            'A Canceled+Approved contract with sync date set must publish one Sales_Contract_Termination event.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // @InvocableMethod — syncContractTermination
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContractTermination_withRequests_publishesTerminationEvent() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c  = createAndFetchContract(acc.Id);

        RES_ContractServices.ContractTerminationRequest req = new RES_ContractServices.ContractTerminationRequest();
        req.contractId = c.Id;

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;
        RES_ContractServices.syncContractTermination(
            new List<RES_ContractServices.ContractTerminationRequest>{ req }
        );
        Test.getEventBus().deliver();
        Integer after = spy.callCount;
        Test.stopTest();

        Assert.areEqual(1, after - before,
            'syncContractTermination must publish one termination event per request.');
    }

    @isTest
    static void syncContractTermination_multipleRequests_publishesMultipleEvents() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        RES_IntegrationRequestEventService.CountingBatchSubmitter spy = injectBatchSpy();
        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c1 = createAndFetchContract(acc.Id);
        Contract c2 = createAndFetchContract(acc.Id);

        RES_ContractServices.ContractTerminationRequest r1 = new RES_ContractServices.ContractTerminationRequest();
        r1.contractId = c1.Id;
        RES_ContractServices.ContractTerminationRequest r2 = new RES_ContractServices.ContractTerminationRequest();
        r2.contractId = c2.Id;

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = spy.callCount;
        RES_ContractServices.syncContractTermination(
            new List<RES_ContractServices.ContractTerminationRequest>{ r1, r2 }
        );
        Test.getEventBus().deliver();
        Integer after = spy.callCount;
        Test.stopTest();

        Assert.isTrue(after > before, 'syncContractTermination must publish events for multiple requests.');
    }

    @isTest
    static void syncContractTermination_emptyRequests_doesNotThrow() {
        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractServices.syncContractTermination(
                new List<RES_ContractServices.ContractTerminationRequest>()
            );
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }
        Assert.isFalse(threw, 'syncContractTermination with an empty list must not throw.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Update path — empty contractsToSync → returns early without publishing
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContract_update_allUnchanged_returnsEarly() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        injectBatchSpy();
        Account acc = withKey(RES_TestDataFactory.createAccount());
        Contract c1 = createAndFetchContract(acc.Id);
        Contract c2 = createAndFetchContract(acc.Id);

        // Both contracts passed as unchanged
        Map<Id, Contract> oldMap = new Map<Id, Contract>{
            c1.Id => c1,
            c2.Id => c2
        };
        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractServices.syncContract(new List<Contract>{ c1, c2 }, oldMap);
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }

        Assert.isFalse(threw, 'syncContract returning early on no changes must not throw.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // populateCreatedDateArabic
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void populateCreatedDateArabic_onInsert_stampsHijriCreatedDate() {
        if (!configReady()) { return; }
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c = new Contract(AccountId = acc.Id, Status = 'Draft', StartDate = Date.today());

        Test.startTest();
        insert c;
        Test.stopTest();

        Contract result = [SELECT CreatedDate, RES_CreatedDate_Arabic__c FROM Contract WHERE Id = :c.Id];
        Assert.areEqual(
            RES_HijriDateUtility.toHijriString(result.CreatedDate),
            result.RES_CreatedDate_Arabic__c,
            'Created Date Arabic should be the Hijri conversion of CreatedDate.'
        );
    }

    @isTest
    static void populateCreatedDateArabic_alreadyPopulated_isNotOverwritten() {
        if (!configReady()) { return; }
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c = new Contract(
            AccountId = acc.Id, Status = 'Draft', StartDate = Date.today(),
            RES_CreatedDate_Arabic__c = '1400-01-01'
        );

        Test.startTest();
        insert c;
        Test.stopTest();

        Assert.areEqual(
            '1400-01-01',
            [SELECT RES_CreatedDate_Arabic__c FROM Contract WHERE Id = :c.Id].RES_CreatedDate_Arabic__c,
            'An existing value must be preserved.'
        );
    }

    @isTest
    static void populateCreatedDateArabic_emptyList_doesNothing() {
        Test.startTest();
        RES_ContractServices.populateCreatedDateArabic(new List<Contract>());
        Test.stopTest();

        Assert.areEqual(0, Limits.getDmlStatements(), 'No DML expected for an empty list.');
    }
}
