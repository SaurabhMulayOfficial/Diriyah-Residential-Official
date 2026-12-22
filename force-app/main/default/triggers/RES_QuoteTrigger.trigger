// DIR-2233: re-shipped with the Quote validity release so every org gets the full set (PR #1092 never deployed).
trigger RES_QuoteTrigger on Quote (before insert, before update) {
    RES_Config_Switch__c config = RES_Config_Switch__c.getOrgDefaults();
    if(config.RES_Triggers_Off__c == false){
        new RES_QuoteTriggerHandler().run();
    }
}