/**
* @ Class Name     	: LES_AutoCreateContract
* @ Description    	: This class is used to automatically create Commercial Leasing Contract. 
* @ Author			: Nikhil Takawale
*/
public with sharing class LES_AutoCreateContract {
    
    @InvocableMethod(label = 'Auto Create Commercial Leasing Contract')
    public static void autoCreateContract(List<Input> inputs) {
        List<Map<String, Object>> inputsMap = new List<Map<String, Object>>();
        if(!inputs.isEmpty()){
            for(Input inputObj : inputs){
                if(inputObj.quoteRecord != null){
                    inputsMap.add(new Map<String, Object>{
                        'sourceId' => (String) inputObj.quoteRecord.Id,
                        'contractPriceOption' => 'NET_UNIT_PRICE_ONLY'
                    });
                }
            }
            if(inputsMap.size() > 0){
                createContractOnQuotes(inputsMap);
            }
        }
    }
    
    private static void createContractOnQuotes(List<Map<String, Object>> inputsMap){
        Id governmentRT = Schema.SObjectType.Contract.getRecordTypeInfosByDeveloperName().get('LES_Government_Commercial_Leasing').getRecordTypeId();
        Id nonGovernmentRT = Schema.SObjectType.Contract.getRecordTypeInfosByDeveloperName().get('LES_Non_Government_Commercial_Leasing').getRecordTypeId();
        Map<String, Id> quoteToContractRecordTypeMap = new Map<String, Id>{
    		'LES_Government_Commercial_Leasing' => governmentRT,
    		'LES_Non_Government_Commercial_Leasing' => nonGovernmentRT
		};
        Invocable.Action action = Invocable.Action.createStandardAction('createContract');
        Set<Id> contractIdSet = new Set<Id>();
        action.setInvocations(inputsMap);
        List<Invocable.Action.Result> results = action.invoke();
        for(Invocable.Action.Result resultObj : results) {
            if(resultObj.isSuccess()) {
                Map<String, Object> outputs = resultObj.getOutputParameters();
                Id contractId = (Id) outputs.get('contractId');
                contractIdSet.add(contractId);
            }
        }
        if(!contractIdSet.isEmpty()){
            List<Quote> quotesLst = new RES_QuoteDAOLayer().getLeasingQuotesByContractIds(contractIdSet, 'Approved');
            List<Contract> contractLstUpdate = new List<Contract>();
            if(!quotesLst.isEmpty()){
                for(Quote quoteObj : quotesLst){
                    Contract contractObj = new Contract(Id = quoteObj.ContractId, SourceQuoteId = quoteObj.Id, SourceOpportunityId = quoteObj.OpportunityId, RecordTypeId = quoteToContractRecordTypeMap.get(quoteObj.RecordType.DeveloperName));
                    contractObj.RES_SIMAH_Status__c = contractObj.RecordTypeId == governmentRT ? 'Exempted' : '';
                    contractLstUpdate.add(contractObj);
                }
            }
            if(!contractLstUpdate.isEmpty()){
                Database.update(contractLstUpdate, false, AccessLevel.SYSTEM_MODE);
            }
        }
    }
    
	public class Input {
        @InvocableVariable public Quote quoteRecord;
    }
}