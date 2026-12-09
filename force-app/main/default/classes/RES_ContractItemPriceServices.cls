/*
 * Class Name  : RES_ContractItemPriceServices
 * Description : Handles synchronization of Contracts when the required
 *               Contract Item Price records (Unit and Payment Plan) exist.
 *               Triggers Contract synchronization only when both CIP types
 *               are present for the associated Contract.
 */

public with sharing class RES_ContractItemPriceServices {
    public RES_ContractItemPriceServices() {}

    @TestVisible private static List<ContractItemPrice> mockExistingCIPs;
    @TestVisible private static List<Contract> mockContractList;
    @TestVisible private static List<String> finalPaymentUpdateErrors = new List<String>();

    public static void syncContracts(List<ContractItemPrice> CIPList){
        if(CIPList.isEmpty())return;

        Set<Id> contractIds = new Set<Id>();
        for(ContractItemPrice cip: CIPList){
            if(cip.ContractId != null){
                if(cip.RES_CIP_Type__c == 'Unit' || cip.RES_CIP_Type__c == 'Payment Plan'){
                    contractIds.add(cip.ContractId);
                }
            }
        }

        if(contractIds.isEmpty())return;

        List<ContractItemPrice> existingCIPs = mockExistingCIPs != null
            ? mockExistingCIPs
            : new RES_ContractItemPriceDAOLayer().getCIPByContractIds(contractIds);

        Map<Id, Boolean> hasUnit = new Map<Id, Boolean>();
        Map<Id, Boolean> hasPaymentPlan = new Map<Id, Boolean>();

        for (ContractItemPrice cip : existingCIPs) {
            if (cip.RES_CIP_Type__c == 'Unit') {
                hasUnit.put(cip.ContractId, true);
            } else if (cip.RES_CIP_Type__c == 'Payment Plan') {
                hasPaymentPlan.put(cip.ContractId, true);
            }
        }

        Set<Id> eligibleContractsToSync = new Set<Id>();

        for (Id contractId : contractIds) {
            if (hasUnit.containsKey(contractId) && hasPaymentPlan.containsKey(contractId)) {
                eligibleContractsToSync.add(contractId);
            }
        }

        if(!eligibleContractsToSync.isEmpty()){
            List<Contract> contractList = mockContractList != null
                ? mockContractList
                : new RES_ContractDAOLayer().getContractsByIds(eligibleContractsToSync);

            try{
                RES_ContractServices.syncContract(contractList, null);
            }catch(Exception e){
                System.debug(e.getMessage());
            }
        }

    }

    /**
     * Before insert/update: spells Price out in English and Arabic
     * Only for CIPs of type 'Unit'. On update it only recalculates when Price changed.
     */
    public static void populatePriceInWords(List<ContractItemPrice> cips, Map<Id, ContractItemPrice> oldMap) {
        for (ContractItemPrice cip : cips) {
            if (cip.RES_CIP_Type__c != 'Unit') continue;
            if (oldMap != null) {
                ContractItemPrice old = oldMap.get(cip.Id);
                if (old != null && old.Price == cip.Price) continue;
            }
            cip.RES_Price_In_Words_English__c = cip.Price == null ? null : RES_NumberToWordsService.toEnglishWords(cip.Price);
            cip.RES_Price_In_Words_Arabic__c = cip.Price == null ? null : RES_NumberToWordsService.toArabicWords(cip.Price);
        }
    }


    // Role developer names (record Label) and the GCEO price threshold come from RES_Contract_Signer_Config__mdt records GCEO / CBDU.
    private static Decimal signatureThreshold() {
        RES_Contract_Signer_Config__mdt cfg = RES_Contract_Signer_Config__mdt.getInstance('GCEO');
        return cfg == null ? null : cfg.RES_Signature_Threshold__c;
    }

    private static String signerRole(String configName) {
        RES_Contract_Signer_Config__mdt cfg = RES_Contract_Signer_Config__mdt.getInstance(configName);
        return cfg == null ? null : cfg.MasterLabel;
    }

    // Username set on the config record (per org); used only to choose between several active users in the same role.
    private static String signerUsername(String configName) {
        RES_Contract_Signer_Config__mdt cfg = RES_Contract_Signer_Config__mdt.getInstance(configName);
        return cfg == null || String.isBlank(cfg.RES_Signer_Username__c) ? null : cfg.RES_Signer_Username__c.trim();
    }

    // One active user in the role -> that user. Several -> the one whose username matches the config username, only if exactly one matches. Otherwise null.
    @TestVisible
    private static Id pickSigner(List<User> roleUsers, String configUsername) {
        if (roleUsers == null || roleUsers.isEmpty()) return null;
        if (roleUsers.size() == 1) return roleUsers[0].Id;
        if (String.isBlank(configUsername)) return null;
        Id match;
        for (User u : roleUsers) {
            if (u.Username != null && u.Username.equalsIgnoreCase(configUsername)) {
                if (match != null) return null;
                match = u.Id;
            }
        }
        return match;
    }

    /**
     * Unit CIP after insert / Price change: sets the Contract's Company Signed By by Unit price
     * (>= 100M -> GCEO, otherwise CBDU) and Company Signed Date (Contract creation date) at the moment Company Signed By is populated.
     */
    public static void populateCompanySigner(List<ContractItemPrice> cips, Map<Id, ContractItemPrice> oldMap) {
        Map<Id, Decimal> unitPriceByContract = new Map<Id, Decimal>();
        for (ContractItemPrice cip : cips) {
            if (cip.ContractId == null || cip.RES_CIP_Type__c != 'Unit' || cip.Price == null) continue;
            if (oldMap != null) {
                ContractItemPrice old = oldMap.get(cip.Id);
                if (old != null && old.Price == cip.Price) continue;
            }
            unitPriceByContract.put(cip.ContractId, cip.Price);
        }
        if (unitPriceByContract.isEmpty()) return;

        String gceoRole = signerRole('GCEO');
        String cbduRole = signerRole('CBDU');
        Decimal gceoThreshold = signatureThreshold();
        if (String.isBlank(gceoRole) || String.isBlank(cbduRole) || gceoThreshold == null) return;
        Map<String, List<User>> usersByRole = new Map<String, List<User>>{ gceoRole => new List<User>(), cbduRole => new List<User>() };
        for (User u : [SELECT Id, Username, UserRole.DeveloperName FROM User
                       WHERE IsActive = true AND UserRole.DeveloperName IN :usersByRole.keySet() WITH SYSTEM_MODE]) {
            usersByRole.get(u.UserRole.DeveloperName).add(u);
        }
        Id gceoId = pickSigner(usersByRole.get(gceoRole), signerUsername('GCEO'));
        Id cbduId = pickSigner(usersByRole.get(cbduRole), signerUsername('CBDU'));

        List<Contract> toUpdate = new List<Contract>();
        for (Contract c : [SELECT Id, CompanySignedId, CompanySignedDate, CreatedDate FROM Contract
                           WHERE Id IN :unitPriceByContract.keySet() WITH SYSTEM_MODE]) {
            Id signer = unitPriceByContract.get(c.Id) >= gceoThreshold ? gceoId : cbduId;
            Id otherSigner = signer == gceoId ? cbduId : gceoId;
            Contract upd = new Contract(Id = c.Id);
            Boolean changed = false;
            if (signer != null && c.CompanySignedId != signer
                    && (c.CompanySignedId == null || c.CompanySignedId == otherSigner)) {
                upd.CompanySignedId = signer;
                changed = true;
            }
            // Date is set to the Contract creation date at the moment Company Signed By is populated.
            if (upd.CompanySignedId != null && c.CompanySignedDate == null) {
                upd.CompanySignedDate = c.CreatedDate.date();
                upd.RES_CompanySignedDate_Arabic__c = RES_HijriDateUtility.toHijriString(c.CreatedDate.date());
            }
            if (changed) toUpdate.add(upd);
        }
        if (!toUpdate.isEmpty()) {
            for (Database.SaveResult sr : Database.update(toUpdate, false, AccessLevel.SYSTEM_MODE)) {
                if (!sr.isSuccess()) System.debug(LoggingLevel.ERROR, 'Company signer update failed: ' + sr.getErrors()[0].getMessage());
            }
        }
    }

    public static void updateFinalPaymentOnContract(List<ContractItemPrice> CIPList) {
        if (CIPList == null || CIPList.isEmpty()) return;

        Set<Id> contractIds = new Set<Id>();
        for (ContractItemPrice cip : CIPList) {
            if (cip.ContractId != null) {
                contractIds.add(cip.ContractId);
            }
        }
        if (contractIds.isEmpty()) return;

        List<ContractItemPrice> lineItems = mockExistingCIPs != null
            ? mockExistingCIPs
            : new RES_ContractItemPriceDAOLayer().getInstallmentsByContractIds(contractIds);
        mockExistingCIPs = null;

        Map<Id, ContractItemPrice> lastInstallmentByContract = new Map<Id, ContractItemPrice>();
        Map<Id, Integer> maxNumberByContract = new Map<Id, Integer>();

        for (ContractItemPrice cip : lineItems) {
            if (cip.RES_Product__r == null || cip.RES_Product__r.RES_Sequence__c == null) continue;
            Integer sequence = cip.RES_Product__r.RES_Sequence__c.intValue();
            Integer currentMax = maxNumberByContract.get(cip.ContractId);
            if (currentMax == null || sequence > currentMax) {
                maxNumberByContract.put(cip.ContractId, sequence);
                lastInstallmentByContract.put(cip.ContractId, cip);
            }
        }

        // Query current Contract values to avoid unnecessary updates
       Map<Id, Contract> currentContracts = new RES_ContractDAOLayer().getContractsForFinalPayment(contractIds);

        List<Contract> contractsToUpdate = new List<Contract>();
        for (Id contractId : contractIds) {
            Decimal newPrice = lastInstallmentByContract.containsKey(contractId)
                ? lastInstallmentByContract.get(contractId).Price
                : null;

            Contract current = currentContracts.get(contractId);
            if (current != null && current.RES_Final_Payment__c != newPrice) {
                contractsToUpdate.add(new Contract(Id = contractId, RES_Final_Payment__c = newPrice));
            }
        }

        if (!contractsToUpdate.isEmpty()) {
            finalPaymentUpdateErrors = new List<String>();
            List<Database.SaveResult> saveResults =
                Database.update(contractsToUpdate, false, AccessLevel.SYSTEM_MODE);
            for (Integer index = 0; index < saveResults.size(); index++) {
                if (!saveResults[index].isSuccess()) {
                    String errorMessage = 'Final Payment update failed for Contract '
                        + contractsToUpdate[index].Id + ': '
                        + saveResults[index].getErrors()[0].getMessage();
                    finalPaymentUpdateErrors.add(errorMessage);
                    System.debug(LoggingLevel.ERROR, errorMessage);
                }
            }
        }
    }

    /**
     * Before insert: the Service Charge quote line is unpriced (kept out of quote totals), so its contract item price takes the
     * stored RES_Service_Charge_Amount__c instead, along with the line's service charge rate and frequency.
     */
    public static void populateServiceChargePrices(List<ContractItemPrice> cips) {
        Set<Id> contractIds = new Set<Id>();
        Set<Id> itemIds = new Set<Id>();
        for (ContractItemPrice cip : cips) {
            if (cip.ContractId != null && cip.ItemId != null) {
                contractIds.add(cip.ContractId);
                itemIds.add(cip.ItemId);
            }
        }
        if (contractIds.isEmpty()) {
            return;
        }

        Map<Id, Id> quoteIdByContractId = new Map<Id, Id>();
        for (Contract contract : [SELECT Id, SourceQuoteId, RES_Quote_Id__c FROM Contract WHERE Id IN :contractIds WITH SYSTEM_MODE]) {
            Id quoteId = contract.SourceQuoteId ?? contract.RES_Quote_Id__c;
            if (quoteId != null) {
                quoteIdByContractId.put(contract.Id, quoteId);
            }
        }
        if (quoteIdByContractId.isEmpty()) {
            return;
        }

        Map<String, QuoteLineItem> lineByQuoteAndProduct = new Map<String, QuoteLineItem>();
        for (QuoteLineItem line : [
            SELECT QuoteId, Product2Id, RES_Service_Charge_Amount__c, RES_Service_Charge_Rate__c, RES_Service_Charge_Frequency__c FROM QuoteLineItem
            WHERE QuoteId IN :quoteIdByContractId.values() AND Product2Id IN :itemIds AND RES_Service_Charge_Amount__c != null
            WITH SYSTEM_MODE
        ]) {
            lineByQuoteAndProduct.put(line.QuoteId + '|' + line.Product2Id, line);
        }

        for (ContractItemPrice cip : cips) {
            QuoteLineItem line = lineByQuoteAndProduct.get(quoteIdByContractId.get(cip.ContractId) + '|' + cip.ItemId);
            if (line == null) {
                continue;
            }
            if (cip.Price == null || cip.Price == 0) {
                cip.Price = line.RES_Service_Charge_Amount__c;
            }
            cip.RES_Service_Charge_Rate__c = cip.RES_Service_Charge_Rate__c ?? line.RES_Service_Charge_Rate__c;
            cip.RES_Service_Charge_Frequency__c = cip.RES_Service_Charge_Frequency__c ?? line.RES_Service_Charge_Frequency__c;
        }
    }

    private static Integer parseInstallmentNumber(String name) {
        if (String.isBlank(name)) return 0;
        String lastToken = name.substringAfterLast(' ').trim();
        if (lastToken.isNumeric()) {
            return Integer.valueOf(lastToken);
        }
        return 0;
    }


}