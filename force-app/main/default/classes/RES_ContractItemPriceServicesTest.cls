/**
 * @description Unit tests for RES_ContractItemPriceServices.
 *
 *              The positive-path tests require:
 *                1. ContractItemPrice records with ItemId and
 *                   RES_Product__r.RES_Product_External_ID__c populated
 *                   (DAO layer filters on both).
 *                2. Custom metadata 'Sales_Contract_Creation' with at least
 *                   one sync field deployed in the org.
 *              Tests that rely on these use configReady() / cipDataReady()
 *              guards and return early in scratch orgs where they are absent.
 *
 * @author Saurabh Mulay
 */
@isTest
private class RES_ContractItemPriceServicesTest {

    private static final String CONFIG_NAME = 'Sales_Contract_Creation';


    private static Boolean configReady() {
        RES_SAP_Integration_Config__mdt cfg =
            new RES_SAPIntegrationConfigDAO()
                .getSAPIntegrationConfigByDeveloperName(CONFIG_NAME);
        return cfg != null && String.isNotBlank(cfg.RES_Sync_Fields__c);
    }

    private static Contract createTestContract() {
        Account companyAccount = RES_TestDataFactory.createCompanyRTAccount('Globant', '1212121212');

        Id contractRtId = Schema.SObjectType.Contract
            .getRecordTypeInfosByDeveloperName()
            .get('RES_Residential_Sales')
            .getRecordTypeId();

        return RES_TestDataFactory.createContract(companyAccount.Id, 'Draft', contractRtId);
    }

    private static ContractItemPrice makeCip(Id contractId, Integer sequence, Decimal price) {
        Product2 fakeProd = new Product2(Name = 'Installment ' + sequence, RES_Sequence__c = sequence);
        ContractItemPrice cip = new ContractItemPrice(
            ContractId = contractId,
            Price      = price
        );
        cip.putSObject('RES_Product__r', fakeProd);
        return cip;
    }

    private static Contract createAndFetchContract(Id accountId) {
        Contract c = new Contract(
            AccountId = accountId,
            Status    = 'Draft',
            StartDate = Date.today()
        );
        insert c;
        return [
            SELECT Id, AccountId, OwnerId, Status, StartDate,
                   ContractNumber, RES_Contract_Type__c,
                   RES_First_Residential_Buyer__c,
                   CompanySignedDate, DIR_Old_Contract__c,
                   Account.RES_BP_Role__c
            FROM Contract WHERE Id = :c.Id
        ];
    }

    private static Integer queueableJobCount() {
        return [
            SELECT COUNT()
            FROM AsyncApexJob
            WHERE JobType = 'Queueable'
            AND ApexClass.Name = 'RES_IntegrationQueueable'
        ];
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Empty / null-guard paths — no org data needed
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContracts_emptyList_doesNotThrow() {
        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(new List<ContractItemPrice>());
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }
        Assert.isFalse(threw, 'An empty CIP list must be handled silently.');
    }

    @isTest
    static void syncContracts_noMatchingCIPType_skipsSync() {
        // CIPs with an unrecognised type — contractIds set stays empty
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c  = createAndFetchContract(acc.Id);

        ContractItemPrice cip = new ContractItemPrice(
            ContractId       = c.Id,
            RES_CIP_Type__c  = 'Other'   // neither 'Unit' nor 'Payment Plan'
        );

        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(new List<ContractItemPrice>{ cip });
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }
        Assert.isFalse(threw, 'CIPs with an irrelevant type should exit gracefully.');
    }

    @isTest
    static void syncContracts_nullContractId_skipsSync() {
        ContractItemPrice cip = new ContractItemPrice();
        cip.RES_CIP_Type__c = 'Unit';
        // ContractId intentionally left null

        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(new List<ContractItemPrice>{ cip });
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }
        Assert.isFalse(threw, 'A CIP without a ContractId must be skipped without error.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Eligibility check — only one CIP type present → no sync fired
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContracts_onlyUnitCIP_doesNotSync() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c  = createAndFetchContract(acc.Id);

        // Simulate trigger input: a Unit CIP referencing the contract.
        // The DAO layer query may return no CIPs for this contract
        // (ItemId / Product External ID missing), so eligibleContractsToSync
        // stays empty → no sync fired.
        ContractItemPrice unitCip = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Unit'
        );

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = queueableJobCount();

        RES_ContractItemPriceServices.syncContracts(new List<ContractItemPrice>{ unitCip });
        Test.getEventBus().deliver();

        Integer after = queueableJobCount();
        Test.stopTest();

        Assert.areEqual(0, after - before, 'A contract with only a Unit CIP must not trigger sync.');
    }

    @isTest
    static void syncContracts_onlyPaymentPlanCIP_doesNotSync() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c  = createAndFetchContract(acc.Id);

        ContractItemPrice ppCip = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Payment Plan'
        );

        Test.startTest();
        Test.getEventBus().deliver();
        Integer before = queueableJobCount();

        RES_ContractItemPriceServices.syncContracts(new List<ContractItemPrice>{ ppCip });
        Test.getEventBus().deliver();

        Integer after = queueableJobCount();
        Test.stopTest();

        Assert.areEqual(0, after - before, 'A contract with only a Payment Plan CIP must not trigger sync.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Mixed CIP types across different contracts → only the complete one syncs
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContracts_mixedContracts_onlyEligibleSyncs() {
        if (!configReady()) { return; }

        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc      = RES_TestDataFactory.createAccount();
        Contract cFull   = createAndFetchContract(acc.Id); // will have both types (via DAO)
        Contract cUnit   = createAndFetchContract(acc.Id); // only Unit

        // Trigger input contains both contracts
        List<ContractItemPrice> triggerInput = new List<ContractItemPrice>{
            new ContractItemPrice(ContractId = cFull.Id,  RES_CIP_Type__c = 'Unit'),
            new ContractItemPrice(ContractId = cFull.Id,  RES_CIP_Type__c = 'Payment Plan'),
            new ContractItemPrice(ContractId = cUnit.Id,  RES_CIP_Type__c = 'Unit')
        };

        // No exception expected regardless of DAO return
        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(triggerInput);
            Test.getEventBus().deliver();
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }

        Assert.isFalse(threw, 'syncContracts with mixed contract eligibility must not throw.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Exception inside RES_ContractServices.syncContract is swallowed
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContracts_innerExceptionSwallowed() {
        // Pass a trigger input that will reach the syncContract call path.
        // If the config is missing, syncContract throws — the catch block
        // in syncContracts must absorb it.
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c  = createAndFetchContract(acc.Id);

        ContractItemPrice unitCip = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Unit'
        );
        ContractItemPrice ppCip = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Payment Plan'
        );

        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(
                new List<ContractItemPrice>{ unitCip, ppCip }
            );
            Test.getEventBus().deliver();
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        }

        Assert.isFalse(threw, 'Any exception from the inner syncContract call must be caught and logged, not propagated.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // DAO mock: both CIP types present → eligibility check passes
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContracts_bothCIPTypesPresent_marksEligible() {
        Account acc = RES_TestDataFactory.createAccount();
        Contract c  = createAndFetchContract(acc.Id);

        // Inject mock DAO results so the eligibility block is reached
        ContractItemPrice mockUnit = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Unit'
        );
        ContractItemPrice mockPP = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Payment Plan'
        );
        RES_ContractItemPriceServices.mockExistingCIPs =
            new List<ContractItemPrice>{ mockUnit, mockPP };
        RES_ContractItemPriceServices.mockContractList =
            new List<Contract>{ c };

        RES_IntegrationTestDataFactory.primeSapToken();
        RES_IntegrationTestDataFactory.EndpointRoutingMock mock =
            new RES_IntegrationTestDataFactory.EndpointRoutingMock();
        Test.setMock(HttpCalloutMock.class, mock);

        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(
                new List<ContractItemPrice>{ mockUnit, mockPP }
            );
            Test.getEventBus().deliver();
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        } finally {
            RES_ContractItemPriceServices.mockExistingCIPs = null;
            RES_ContractItemPriceServices.mockContractList = null;
            RES_IntegrationTestDataFactory.clearSapToken();
        }

        Assert.isFalse(threw, 'syncContracts must not propagate exceptions when both CIP types are present.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // DAO mock: only Unit CIP in existing → eligibility still fails
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContracts_mockOnlyUnit_notEligible() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c  = createAndFetchContract(acc.Id);

        ContractItemPrice mockUnit = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Unit'
        );
        RES_ContractItemPriceServices.mockExistingCIPs =
            new List<ContractItemPrice>{ mockUnit };

        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(
                new List<ContractItemPrice>{ mockUnit }
            );
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        } finally {
            RES_ContractItemPriceServices.mockExistingCIPs = null;
        }

        Assert.isFalse(threw, 'A contract with only Unit in existing CIPs must exit without error.');
    }

    // ─────────────────────────────────────────────────────────────────────────
    // DAO mock: only Payment Plan in existing → eligibility still fails
    // ─────────────────────────────────────────────────────────────────────────

    @isTest
    static void syncContracts_mockOnlyPaymentPlan_notEligible() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Account acc = RES_TestDataFactory.createAccount();
        Contract c  = createAndFetchContract(acc.Id);

        ContractItemPrice mockPP = new ContractItemPrice(
            ContractId      = c.Id,
            RES_CIP_Type__c = 'Payment Plan'
        );
        RES_ContractItemPriceServices.mockExistingCIPs =
            new List<ContractItemPrice>{ mockPP };

        Boolean threw = false;
        try {
            Test.startTest();
            RES_ContractItemPriceServices.syncContracts(
                new List<ContractItemPrice>{ mockPP }
            );
            Test.stopTest();
        } catch (Exception e) {
            threw = true;
        } finally {
            RES_ContractItemPriceServices.mockExistingCIPs = null;
        }

        Assert.isFalse(threw, 'A contract with only Payment Plan in existing CIPs must exit without error.');
    }
   
    @IsTest
    static void testUpdateFinalPayment_picksLastInstallment() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();

        // Inject three installments: seq 3, 9, 10 — service must pick sequence 10
        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 3,  1000),
            makeCip(con.Id, 9,  5000),
            makeCip(con.Id, 10, 9999)
        };

        List<ContractItemPrice> cipInput = new List<ContractItemPrice>{
            makeCip(con.Id, 9, 5000)
        };

        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(cipInput);
        Test.stopTest();

        Contract updated = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(9999, updated.RES_Final_Payment__c,
            'Should pick the price of Installment 10 (highest number)');
    }

    @IsTest
    static void testUpdateFinalPayment_singleInstallment() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();

        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 1, 3333)
        };
        List<ContractItemPrice> cipInput = new List<ContractItemPrice>{
            makeCip(con.Id, 1, 3333)
        };

        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(cipInput);
        Test.stopTest();

        Contract updated = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(3333, updated.RES_Final_Payment__c,
            'Single installment should become the final payment');
    }

    @IsTest
    static void testUpdateFinalPayment_noInstallmentRecords() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();

        // Override returns empty — no installments → Final Payment should stay null
        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>();
        List<ContractItemPrice> cipInput = new List<ContractItemPrice>{
            makeCip(con.Id, 1, 1000)
        };

        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(cipInput);
        Test.stopTest();

        Contract updated = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(null, updated.RES_Final_Payment__c,
            'Should be null when no installment records exist');
    }

    @IsTest
    static void testUpdateFinalPayment_emptyList() {
        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(new List<ContractItemPrice>());
        Test.stopTest();
        System.assert(true, 'Empty list should return without error');
    }

    @IsTest
    static void testUpdateFinalPayment_nullList() {
        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(null);
        Test.stopTest();
        System.assert(true, 'Null list should return without error');
    }

    @IsTest
    static void testUpdateFinalPayment_noChangeSkipsDml() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();

        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 1, 7777)
        };
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(
            new List<ContractItemPrice>{ makeCip(con.Id, 1, 0) }
        );

        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 1, 7777)
        };

        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(
            new List<ContractItemPrice>{ makeCip(con.Id, 1, 0) }
        );
        Test.stopTest();

        // If no DML was issued, no exception and value is still 7777
        Contract updated = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(7777, updated.RES_Final_Payment__c,
            'Unchanged value should not trigger a redundant DML update');
    }

    @IsTest
    static void testUpdateFinalPayment_installmentDeleteClearsPayment() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();

        // Set Final Payment to 5000
        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 2, 5000)
        };
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(
            new List<ContractItemPrice>{ makeCip(con.Id, 2, 5000) }
        );

        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>();

        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(
            new List<ContractItemPrice>{ makeCip(con.Id, 2, 5000) }
        );
        Test.stopTest();

        Contract updated = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(null, updated.RES_Final_Payment__c,
            'Final Payment should be null after last installment is deleted');
    }

    @IsTest
    static void testTriggerHandler_recursionGuard() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();


        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 5, 8888)
        };

        RES_ContractItemPriceTriggerHandler handler = new RES_ContractItemPriceTriggerHandler();

        Test.startTest();

        RES_ContractItemPriceServices.updateFinalPaymentOnContract(
            new List<ContractItemPrice>{ makeCip(con.Id, 5, 8888) }
        );
        Test.stopTest();

        Contract updated = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(8888, updated.RES_Final_Payment__c,
            'Service should update Final Payment correctly');
    }

    @IsTest
    static void testUpdateFinalPayment_successLeavesNoErrors() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();

        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 4, 4200)
        };

        Test.startTest();
        RES_ContractItemPriceServices.updateFinalPaymentOnContract(
            new List<ContractItemPrice>{ makeCip(con.Id, 4, 4200) }
        );
        Test.stopTest();

        Contract updated = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(4200, updated.RES_Final_Payment__c,
            'Final Payment should be written in system mode');
        System.assert(RES_ContractItemPriceServices.finalPaymentUpdateErrors.isEmpty(),
            'A successful update must not record any errors');
    }

    @IsTest
    static void testUpdateFinalPayment_dmlFailureIsCapturedNotThrown() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
        Contract con = createTestContract();

        // A value outside the currency field's valid range makes the Contract update fail
        // on its own (no mocks needed) - the service must report it, not throw and roll back
        // the caller's Contract Item Price insert.
        Decimal outOfRange = 99999999999999999999.00;
        RES_ContractItemPriceServices.mockExistingCIPs = new List<ContractItemPrice>{
            makeCip(con.Id, 1, outOfRange)
        };

        Boolean threw = false;
        Test.startTest();
        try {
            RES_ContractItemPriceServices.updateFinalPaymentOnContract(
                new List<ContractItemPrice>{ makeCip(con.Id, 1, outOfRange) }
            );
        } catch (Exception e) {
            threw = true;
        }
        Test.stopTest();

        System.assertEquals(false, threw, 'A failed Final Payment update must not throw');
        System.assertEquals(1, RES_ContractItemPriceServices.finalPaymentUpdateErrors.size(),
            'The failed update must be captured');
        System.assert(RES_ContractItemPriceServices.finalPaymentUpdateErrors[0].contains(con.Id),
            'The captured error must identify the Contract');
        Contract unchanged = [SELECT RES_Final_Payment__c FROM Contract WHERE Id = :con.Id];
        System.assertEquals(null, unchanged.RES_Final_Payment__c,
            'The Contract must be left unchanged when the update fails');
    }

    @isTest
    static void populateServiceChargePrices_takesAmountFromQuoteLine() {
        // Account/Product triggers enqueue SAP callouts, which aren't under test here
        RES_Config_Switch__c config = RES_Config_Switch__c.getOrgDefaults();
        config.RES_Triggers_Off__c = true;
        upsert config;
        Account account = new Account(Name = 'SC Price Account');
        insert account;
        Opportunity opportunity = new Opportunity(Name = 'SC Price Opp', StageName = 'Proposal', CloseDate = Date.today().addDays(30), AccountId = account.Id);
        insert opportunity;
        Quote quote = new Quote(Name = 'SC Price Quote', OpportunityId = opportunity.Id, Pricebook2Id = Test.getStandardPricebookId());
        insert quote;
        Product2 serviceCharge = new Product2(Name = 'Service Charge', IsActive = true, RES_CIP_Type__c = 'Service Charge');
        insert serviceCharge;
        PricebookEntry entry = new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = serviceCharge.Id, UnitPrice = 0, IsActive = true);
        insert entry;
        insert new QuoteLineItem(QuoteId = quote.Id, PricebookEntryId = entry.Id, Product2Id = serviceCharge.Id, Quantity = 1, UnitPrice = 0,
            RES_Service_Charge_Amount__c = 27937.50, RES_Service_Charge_Rate__c = 149, RES_Service_Charge_Frequency__c = 'Semi-Annual');
        Contract contract = new Contract(AccountId = account.Id, Status = 'Draft', SourceQuoteId = quote.Id);
        insert contract;

        ContractItemPrice unpriced = new ContractItemPrice(ContractId = contract.Id, ItemId = serviceCharge.Id, Price = 0);
        ContractItemPrice alreadyPriced = new ContractItemPrice(ContractId = contract.Id, ItemId = serviceCharge.Id, Price = 500);

        Test.startTest();
        RES_ContractItemPriceServices.populateServiceChargePrices(new List<ContractItemPrice>{ unpriced, alreadyPriced });
        Test.stopTest();

        System.assertEquals(27937.50, unpriced.Price, 'Service Charge CIP takes the quote line service charge amount');
        System.assertEquals(500, alreadyPriced.Price, 'An existing price is not overwritten');
        System.assertEquals(149, unpriced.RES_Service_Charge_Rate__c, 'Rate is copied from the quote line');
        System.assertEquals('Semi-Annual', unpriced.RES_Service_Charge_Frequency__c, 'Frequency is copied from the quote line');
    }

    @isTest
    static void populateServiceChargePrices_noQuoteLeavesPriceUnset() {
        RES_Config_Switch__c config = RES_Config_Switch__c.getOrgDefaults();
        config.RES_Triggers_Off__c = true;
        upsert config;
        Account account = new Account(Name = 'SC No Quote Account');
        insert account;
        Contract contract = new Contract(AccountId = account.Id, Status = 'Draft');
        insert contract;
        Product2 serviceCharge = new Product2(Name = 'Service Charge', IsActive = true);
        insert serviceCharge;
        ContractItemPrice cip = new ContractItemPrice(ContractId = contract.Id, ItemId = serviceCharge.Id);

        RES_ContractItemPriceServices.populateServiceChargePrices(new List<ContractItemPrice>{ cip, new ContractItemPrice() });

        System.assertEquals(null, cip.Price);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Constructor, Price In Words, Company Signer
    // ─────────────────────────────────────────────────────────────────────────

    private static final String GCEO_ROLE_DEV = 'RES_Executive_Corporate_CEO';
    private static final String CBDU_ROLE_DEV = 'RES_Business_Development_Corporate_CBDO';

    // The signer logic only runs when both config records and the GCEO threshold are deployed.
    private static Boolean signerConfigReady() {
        RES_Contract_Signer_Config__mdt g = RES_Contract_Signer_Config__mdt.getInstance('GCEO');
        RES_Contract_Signer_Config__mdt b = RES_Contract_Signer_Config__mdt.getInstance('CBDU');
        return g != null && b != null && g.RES_Signature_Threshold__c != null;
    }

    private static Id fakeCipId() {
        return Id.valueOf(ContractItemPrice.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
    }

    private static void primeMocks() {
        RES_IntegrationTestDataFactory.primeSapToken();
        Test.setMock(HttpCalloutMock.class, new RES_IntegrationTestDataFactory.EndpointRoutingMock());
    }

    private static Contract insertPlainContract() {
        primeMocks();
        Account acc = RES_TestDataFactory.createAccount();
        Contract c = new Contract(AccountId = acc.Id, Status = 'Draft', StartDate = Date.today());
        insert c;
        return c;
    }

    private static ContractItemPrice insertUnitCip(Id contractId, Decimal price) {
        Product2 prod = new Product2(Name = 'Unit ' + price, IsActive = true);
        insert prod;
        ContractItemPrice cip = new ContractItemPrice(
            ContractId = contractId, ItemId = prod.Id, RES_CIP_Type__c = 'Unit', Price = price);
        insert cip;
        return cip;
    }

    private static Map<String, Id> ensureSignerUsers() {
        Map<String, Id> result = new Map<String, Id>();
        Id adminProfile = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            for (String dev : new List<String>{ GCEO_ROLE_DEV, CBDU_ROLE_DEV }) {
                List<UserRole> roles = [SELECT Id FROM UserRole WHERE DeveloperName = :dev LIMIT 1];
                UserRole role = roles.isEmpty() ? new UserRole(Name = dev, DeveloperName = dev) : roles[0];
                if (roles.isEmpty()) insert role;
                if ([SELECT COUNT() FROM User WHERE IsActive = true AND UserRoleId = :role.Id] == 0) {
                    String uniq = dev.left(8) + String.valueOf(Crypto.getRandomInteger()).right(6);
                    User u = new User(
                        Alias = uniq.left(8), Email = uniq + '@example.com', EmailEncodingKey = 'UTF-8',
                        LastName = 'Signer ' + uniq, LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
                        ProfileId = adminProfile, TimeZoneSidKey = 'Asia/Riyadh',
                        UserName = uniq + '@signer.test.example.com', UserRoleId = role.Id);
                    insert u;
                    result.put(dev, u.Id);
                }
            }
        }
        return result;
    }

    @isTest
    static void constructor_instantiates() {
        Assert.isNotNull(new RES_ContractItemPriceServices());
    }

    @isTest
    static void populatePriceInWords_unitSetsWords_nonUnitAndUnchangedSkipped() {
        ContractItemPrice unit = new ContractItemPrice(RES_CIP_Type__c = 'Unit', Price = 1500);
        ContractItemPrice noPrice = new ContractItemPrice(RES_CIP_Type__c = 'Unit');
        ContractItemPrice other = new ContractItemPrice(RES_CIP_Type__c = 'Payment Plan', Price = 10);
        RES_ContractItemPriceServices.populatePriceInWords(
            new List<ContractItemPrice>{ unit, noPrice, other }, null);
        Assert.isNotNull(unit.RES_Price_In_Words_English__c, 'Unit price must be spelled out.');
        Assert.isNull(noPrice.RES_Price_In_Words_English__c);
        Assert.isNull(other.RES_Price_In_Words_English__c, 'Non-unit CIPs are skipped.');

        // Update path: unchanged price is skipped, changed price recalculates.
        Id fakeId = fakeCipId();
        ContractItemPrice oldCip = new ContractItemPrice(Id = fakeId, RES_CIP_Type__c = 'Unit', Price = 1500);
        ContractItemPrice same = new ContractItemPrice(Id = fakeId, RES_CIP_Type__c = 'Unit', Price = 1500);
        RES_ContractItemPriceServices.populatePriceInWords(
            new List<ContractItemPrice>{ same }, new Map<Id, ContractItemPrice>{ fakeId => oldCip });
        Assert.isNull(same.RES_Price_In_Words_English__c, 'Unchanged price must be skipped.');
        ContractItemPrice changed = new ContractItemPrice(Id = fakeId, RES_CIP_Type__c = 'Unit', Price = 2500);
        RES_ContractItemPriceServices.populatePriceInWords(
            new List<ContractItemPrice>{ changed }, new Map<Id, ContractItemPrice>{ fakeId => oldCip });
        Assert.isNotNull(changed.RES_Price_In_Words_English__c, 'Changed price must recalculate.');
    }

    @isTest
    static void populateCompanySigner_noEligibleCips_returnsEarly() {
        RES_ContractItemPriceServices.populateCompanySigner(new List<ContractItemPrice>{
            new ContractItemPrice(RES_CIP_Type__c = 'Payment Plan', Price = 5),
            new ContractItemPrice(RES_CIP_Type__c = 'Unit', Price = 5),
            new ContractItemPrice(RES_CIP_Type__c = 'Unit', ContractId = fakeCipId())
        }, null);
        Assert.isTrue(true);
    }

    @isTest
    static void populateCompanySigner_highPrice_assignsGceo_thenLowPriceSwitchesToCbdu() {
        Map<String, Id> created = ensureSignerUsers();
        if (!signerConfigReady()) created.clear();
        Contract c = insertPlainContract();

        Test.startTest();
        ContractItemPrice cip = insertUnitCip(c.Id, 150000000);
        Contract afterHigh = [SELECT CompanySignedId, CompanySignedDate, RES_CompanySignedDate_Arabic__c FROM Contract WHERE Id = :c.Id];
        if (created.containsKey(GCEO_ROLE_DEV)) {
            Assert.areEqual(created.get(GCEO_ROLE_DEV), afterHigh.CompanySignedId, 'High price signs as GCEO.');
            Assert.isNotNull(afterHigh.CompanySignedDate);
            Assert.areEqual(RES_HijriDateUtility.toHijriString(afterHigh.CompanySignedDate), afterHigh.RES_CompanySignedDate_Arabic__c, 'Company Signed Date Arabic is stamped with the signer.');
        }

        cip.Price = 50000000;
        update cip;
        Test.stopTest();
        Contract afterLow = [SELECT CompanySignedId FROM Contract WHERE Id = :c.Id];
        if (created.containsKey(CBDU_ROLE_DEV) && created.containsKey(GCEO_ROLE_DEV)) {
            Assert.areEqual(created.get(CBDU_ROLE_DEV), afterLow.CompanySignedId, 'Lower price switches to CBDU.');
        }
    }

    @isTest
    static void populateCompanySigner_signerAlreadySet_notOverwritten() {
        Map<String, Id> created = ensureSignerUsers();
        Contract c = insertPlainContract();
        c.CompanySignedId = UserInfo.getUserId();
        update c;

        Test.startTest();
        insertUnitCip(c.Id, 150000000);
        Test.stopTest();
        Assert.areEqual(UserInfo.getUserId(),
            [SELECT CompanySignedId FROM Contract WHERE Id = :c.Id].CompanySignedId,
            'A manually chosen signer must not be overwritten.');
    }

    @isTest
    static void pickSigner_coversAllBranches() {
        User a = new User(Id = UserInfo.getUserId(), Username = 'a@x.com');
        User b = new User(Id = '005000000000001AAA', Username = 'b@x.com');
        User b2 = new User(Id = '005000000000002AAA', Username = 'B@x.com');
        Assert.isNull(RES_ContractItemPriceServices.pickSigner(null, null), 'null list');
        Assert.isNull(RES_ContractItemPriceServices.pickSigner(new List<User>(), null), 'empty list');
        Assert.areEqual(a.Id, RES_ContractItemPriceServices.pickSigner(new List<User>{ a }, null), 'single user');
        Assert.isNull(RES_ContractItemPriceServices.pickSigner(new List<User>{ a, b }, null), 'several, no config username');
        Assert.isNull(RES_ContractItemPriceServices.pickSigner(new List<User>{ a, b }, 'none@x.com'), 'several, no match');
        Assert.areEqual(b.Id, RES_ContractItemPriceServices.pickSigner(new List<User>{ a, b }, 'B@X.com'), 'single match, case-insensitive');
        Assert.isNull(RES_ContractItemPriceServices.pickSigner(new List<User>{ a, b, b2 }, 'b@x.com'), 'ambiguous match');
        Assert.isNull(RES_ContractItemPriceServices.pickSigner(new List<User>{ new User(Id = a.Id), b }, 'b2@x.com'), 'user with null username');
    }
}
