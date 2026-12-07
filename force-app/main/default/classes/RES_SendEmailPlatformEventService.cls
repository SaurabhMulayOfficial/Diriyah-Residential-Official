public without sharing class RES_SendEmailPlatformEventService {
    public RES_SendEmailPlatformEventService() {}

    public static void processEventsForDuplicationEmails(List<RES_Send_Email__e> events){
        if (events == null || events.isEmpty()) {
            return;
        }

        List<RES_Send_Email__e> eventsToProcess = new List<RES_Send_Email__e>();
        for(RES_Send_Email__e e: events){
            if(e.Type__c == 'Lead Duplication'){
                eventsToProcess.add(e);
            }
        }

        if(eventsToProcess.size() <= 0){
            return;
        }

        Set<String> groupNames = new Set<String>();
        for(RES_Send_Email__e e: eventsToProcess){
            if(e.Group__c != null){
                groupNames.add(e.Group__c);
            }
        }

        Map<String, Set<String>> groupToEmailsMapping = new RES_GroupMemberDAOLayer().getGroupMembersByGroupNames(groupNames);
        List<RES_EmailUtilityService> emailUtility = new List<RES_EmailUtilityService>();

        // Owner recipients (e.g. owner of the existing lead)
        Set<Id> recipientUserIds = new Set<Id>();
        for(RES_Send_Email__e e: eventsToProcess){
            if(String.isNotBlank(e.Recipient_User_Ids__c)){
                for(String idStr: e.Recipient_User_Ids__c.split(',')){
                    if(String.isNotBlank(idStr.trim())) recipientUserIds.add(Id.valueOf(idStr.trim()));
                }
            }
        }
        Map<Id, User> recipientUsers = new Map<Id, User>();
        if(!recipientUserIds.isEmpty()){
            List<User> users = new RES_UserDAOLayer().getUsersById(recipientUserIds);
            if(users != null){
                recipientUsers = new Map<Id, User>(users);
            }
        }

        // Template is metadata driven: event.Template__c comes from Lead_Deduplication_Rule__mdt.Notification_Template__c
        Set<String> templates = new Set<String>();
        for(RES_Send_Email__e e: eventsToProcess){
            if(String.isNotBlank(e.Template__c)) templates.add(e.Template__c);
        }

        Map<String, RES_Apex_Email_Template__mdt> apexTemplates = new RES_ApexEmailTemplateDAO().getApexTemplateByName(templates);

        for(RES_Send_Email__e event: eventsToProcess){
            if(event.OrgWideAddressID__c == null ){
                continue;
            }
            String templateName = event.Template__c;
            if(String.isBlank(templateName) || !apexTemplates.containsKey(templateName)){
                continue;
            }
            RES_Apex_Email_Template__mdt emailTemplate = apexTemplates.get(templateName);
            String htmlBody = emailTemplate.Html_Body__c;
            String subject = emailTemplate.Subject__c;

            List<String> mergeFields = String.isBlank(event.Merge_Fields__c)
                    ? new List<String>()
                    : event.Merge_Fields__c.split('\\~\\|\\~');

            Set<String> emails = new Set<String>();
            if(event.Group__c != null && groupToEmailsMapping.containsKey(event.Group__c)){
                emails.addAll(groupToEmailsMapping.get(event.Group__c));
            }
            if(String.isNotBlank(event.Recipient_User_Ids__c)){
                for(String idStr: event.Recipient_User_Ids__c.split(',')){
                    if(String.isBlank(idStr)) continue;
                    Id userId = Id.valueOf(idStr.trim());
                    if(recipientUsers.containsKey(userId) && recipientUsers.get(userId).Email != null){
                        emails.add(recipientUsers.get(userId).Email);
                    }
                }
            }

            for(String email: emails){
                RES_EmailUtilityService utilNode = new RES_EmailUtilityService();
                utilNode.setToAddresses(new List<String>{email});
                utilNode.setHtmlBody(htmlBody,mergeFields);
                utilNode.setOrgWideEmailAddressId(event.OrgWideAddressID__c);
                utilNode.setSubject(subject);
                emailUtility.add(utilNode);
            }
        }

        if(emailUtility.size() > 0){
            try{
                RES_EmailService.sendEmail(emailUtility);
            }
            catch(Exception e){
                System.debug('Exception Sending Lead Duplication Emails Through Platform Event ' + e.getMessage());
            }
        }
    } 
}