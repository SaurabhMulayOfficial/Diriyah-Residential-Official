/**
 * @class name   : RES_LeadMiddleware
 * @description  : Segregates Lead trigger records by record type (Residential vs Commercial/Leasing)
 *                 and runs each segment's handler only if its own Config Switch flag is off.
 *                 Residential -> RES_Config_Switch__c.RES_Triggers_Off__c
 *                 Commercial  -> LES_Config_Switch__c.LES_Triggers_Off__c
 */
public with sharing class RES_LeadMiddleware {

    private static final Set<String> RESIDENTIAL_RTS = new Set<String>{ 'RES_Individual', 'RES_Company' };
    private static final Set<String> COMMERCIAL_RTS  = new Set<String>{
        'LES_Government_Commercial_Leasing', 'LES_Non_Government_Commercial_Leasing'
    };

    private static Map<Id, String> rtDevNameById {
        get {
            if (rtDevNameById == null) {
                rtDevNameById = new Map<Id, String>();
                for (Schema.RecordTypeInfo info : Schema.SObjectType.Lead.getRecordTypeInfosByDeveloperName().values()) {
                    rtDevNameById.put(info.getRecordTypeId(), info.getDeveloperName());
                }
            }
            return rtDevNameById;
        }
        private set;
    }

    public static void run() {
        List<Lead> source = Trigger.isDelete ? (List<Lead>) Trigger.old : (List<Lead>) Trigger.new;

        List<Lead> resLeads = new List<Lead>();
        List<Lead> lesLeads = new List<Lead>();

        for (Lead l : source) {
            String rt = l.RecordTypeId == null ? null : rtDevNameById.get(l.RecordTypeId);
            if (COMMERCIAL_RTS.contains(rt)) {
                lesLeads.add(l);
            } else if (rt == null || RESIDENTIAL_RTS.contains(rt)) {
                resLeads.add(l);
            }
        }
        try{
            if (!resLeads.isEmpty() && !RES_Config_Switch__c.getOrgDefaults().RES_Triggers_Off__c) {
                new RES_LeadTriggerHandler().setContext(resLeads, oldMapFor(resLeads)).run();
            }
        }
        catch (Exception e) {
            System.debug('Error occurred while processing residential leads: ' + e.getMessage());
        }

        try{
            if (!lesLeads.isEmpty() && !LES_Config_Switch__c.getOrgDefaults().LES_Triggers_Off__c) {
                new LES_LeadTriggerHandler().setContext(lesLeads, oldMapFor(lesLeads)).run();
            }
        }
        catch (Exception e) {
            System.debug('Error occurred while processing commercial leads: ' + e.getMessage());
        }
    }

    private static Map<Id, Lead> oldMapFor(List<Lead> leads) {
        if (Trigger.oldMap == null) { return null; }
        Map<Id, Lead> result = new Map<Id, Lead>();
        for (Lead l : leads) {
            if (l.Id != null && Trigger.oldMap.containsKey(l.Id)) {
                result.put(l.Id, (Lead) Trigger.oldMap.get(l.Id));
            }
        }
        return result;
    }
}
