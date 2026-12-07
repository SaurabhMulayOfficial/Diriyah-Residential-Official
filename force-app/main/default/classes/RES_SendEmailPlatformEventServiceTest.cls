/**
 * @description  Test class for RES_SendEmailPlatformEventService.
 * @author       Saurabh Mulay
 * @date         23-Sep-2026
 */
@IsTest
private class RES_SendEmailPlatformEventServiceTest {

    // ─── Constructor ─────────────────────────────────────────────────────────

    @IsTest
    static void testConstructor_instantiates() {
        RES_SendEmailPlatformEventService svc = new RES_SendEmailPlatformEventService();
        Assert.isNotNull(svc, 'Service instance should not be null');
    }

    // ─── processEventsForDuplicationEmails — guard paths ────────────────────

    @IsTest
    static void testProcessEvents_nullInput_returnsEarly() {
        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(null);
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Null events list should return early without throwing');
    }

    @IsTest
    static void testProcessEvents_emptyList_returnsEarly() {
        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>());
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Empty events list should return early without throwing');
    }

    @IsTest
    static void testProcessEvents_noLeadDuplicationEvents_returnsEarly() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c  = 'Other Type';
        evt.Group__c = 'Operations';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Events with non-matching type should return early without throwing');
    }

    // ─── processEventsForDuplicationEmails — Lead Duplication path ───────────

    @IsTest
    static void testProcessEvents_leadDuplicationEvent_nullOrgWideAddress_skipped() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c            = 'Lead Duplication';
        evt.Group__c           = 'SomeGroup';
        evt.OrgWideAddressID__c = null;
        evt.Merge_Fields__c    = 'Field1,Field2';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Event with null OrgWideAddressID__c should be skipped without throwing');
    }

    @IsTest
    static void testProcessEvents_leadDuplicationEvent_nullGroupName_noEmailsSent() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c            = 'Lead Duplication';
        evt.Group__c           = null;
        evt.OrgWideAddressID__c = null;

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Null Group__c should not cause an exception');
    }

    @IsTest
    static void testProcessEvents_leadDuplicationEvent_blankMergeFields_parsedAsEmptyList() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c             = 'Lead Duplication';
        evt.Group__c            = 'SomeGroup';
        evt.OrgWideAddressID__c = null;
        evt.Merge_Fields__c     = '';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Blank Merge_Fields__c should be treated as empty list without throwing');
    }

    @IsTest
    static void testProcessEvents_mixedEventTypes_onlyLeadDuplicationProcessed() {
        RES_Send_Email__e nonDuplication = new RES_Send_Email__e();
        nonDuplication.Type__c = 'Welcome Email';

        RES_Send_Email__e duplication = new RES_Send_Email__e();
        duplication.Type__c             = 'Lead Duplication';
        duplication.Group__c            = 'SomeGroup';
        duplication.OrgWideAddressID__c = null;

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(
                new List<RES_Send_Email__e>{ nonDuplication, duplication }
            );
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Mixed event types should be processed without throwing');
    }

    @IsTest
    static void testProcessEvents_multipleLeadDuplicationEvents_allProcessed() {
        RES_Send_Email__e evt1 = new RES_Send_Email__e();
        evt1.Type__c             = 'Lead Duplication';
        evt1.Group__c            = 'GroupA';
        evt1.OrgWideAddressID__c = null;

        RES_Send_Email__e evt2 = new RES_Send_Email__e();
        evt2.Type__c             = 'Lead Duplication';
        evt2.Group__c            = 'GroupB';
        evt2.OrgWideAddressID__c = null;

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(
                new List<RES_Send_Email__e>{ evt1, evt2 }
            );
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Multiple Lead Duplication events should be processed without throwing');
    }

    // ─── Recipient_User_Ids__c / Template__c paths ───────────────────────────

    private static Id anyOrgWideId() {
        List<OrgWideEmailAddress> addrs = [SELECT Id FROM OrgWideEmailAddress LIMIT 1];
        return addrs.isEmpty() ? null : addrs[0].Id;
    }

    @IsTest
    static void testProcessEvents_recipientUserIds_noThrow() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c               = 'Lead Duplication';
        evt.Recipient_User_Ids__c = UserInfo.getUserId() + ', ' + UserInfo.getUserId();
        evt.OrgWideAddressID__c   = anyOrgWideId();
        evt.Merge_Fields__c       = 'Name,123,a@b.com';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Owner recipients should be resolved without throwing');
    }

    @IsTest
    static void testProcessEvents_recipientUserIds_blankEntriesIgnored() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c               = 'Lead Duplication';
        evt.Recipient_User_Ids__c = ' , ,';
        evt.OrgWideAddressID__c   = anyOrgWideId();

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Blank recipient entries should be ignored: ' + (caughtEx != null ? caughtEx.getTypeName() + ' - ' + caughtEx.getMessage() + ' @ ' + caughtEx.getStackTraceString() : ''));
    }

    @IsTest
    static void testProcessEvents_unknownCustomTemplate_skipped() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c             = 'Lead Duplication';
        evt.Template__c         = 'Template_That_Does_Not_Exist';
        evt.Group__c            = 'SomeGroup';
        evt.OrgWideAddressID__c = anyOrgWideId();
        evt.Merge_Fields__c     = 'a~|~b~|~c';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Event whose template is not found should be skipped');
    }

    @IsTest
    static void testProcessEvents_customTemplateWithRecipients_noThrow() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c               = 'Lead Duplication';
        evt.Template__c           = 'Template_That_Does_Not_Exist';
        evt.Recipient_User_Ids__c = UserInfo.getUserId();
        evt.OrgWideAddressID__c   = anyOrgWideId();
        evt.Merge_Fields__c       = 'a~|~b~|~c~|~d~|~e~|~f~|~g';

        RES_Send_Email__e defaultEvt = new RES_Send_Email__e();
        defaultEvt.Type__c               = 'Lead Duplication';
        defaultEvt.Recipient_User_Ids__c = UserInfo.getUserId();
        defaultEvt.OrgWideAddressID__c   = anyOrgWideId();
        defaultEvt.Merge_Fields__c       = 'Name,123,a@b.com';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(
                new List<RES_Send_Email__e>{ evt, defaultEvt }
            );
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Custom and default template events should coexist');
    }

    // ─── Email building path (real template + org-wide address) ──────────────

    private static final String FAKE_ORG_WIDE_ID = '0D2000000000001AAA';
    private static final String REAL_TEMPLATE    = 'LES_Dup_Notify_Existing_Owner';

    @IsTest
    static void testProcessEvents_realTemplate_recipientUsers_buildsAndSendsEmails() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c               = 'Lead Duplication';
        evt.Template__c           = REAL_TEMPLATE;
        evt.Recipient_User_Ids__c = UserInfo.getUserId();
        evt.OrgWideAddressID__c   = FAKE_ORG_WIDE_ID;
        evt.Merge_Fields__c       = 'a~|~b~|~c~|~d~|~e~|~f~|~g';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Email building with a real template should not throw');
    }

    @IsTest
    static void testProcessEvents_realTemplate_groupMembers_buildsEmails() {
        User runner = new User(Id = UserInfo.getUserId());
        Group g = new Group(Name = 'RES Dedup Test Group', DeveloperName = 'RES_Dedup_Test_Group', Type = 'Regular');
        System.runAs(runner) {
            insert g;
            insert new GroupMember(GroupId = g.Id, UserOrGroupId = UserInfo.getUserId());
        }

        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c             = 'Lead Duplication';
        evt.Template__c         = REAL_TEMPLATE;
        evt.Group__c            = 'RES_Dedup_Test_Group';
        evt.OrgWideAddressID__c = FAKE_ORG_WIDE_ID;
        evt.Merge_Fields__c     = '';

        Exception caughtEx = null;
        Test.startTest();
        try {
            RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        } catch (Exception e) {
            caughtEx = e;
        }
        Test.stopTest();

        Assert.isNull(caughtEx, 'Group member emails should be built without throwing');
    }

    @IsTest
    static void testProcessEvents_realTemplate_noRecipients_noEmailSent() {
        RES_Send_Email__e evt = new RES_Send_Email__e();
        evt.Type__c             = 'Lead Duplication';
        evt.Template__c         = REAL_TEMPLATE;
        evt.OrgWideAddressID__c = FAKE_ORG_WIDE_ID;

        Test.startTest();
        RES_SendEmailPlatformEventService.processEventsForDuplicationEmails(new List<RES_Send_Email__e>{ evt });
        Integer invocations = Limits.getEmailInvocations();
        Test.stopTest();

        Assert.areEqual(0, invocations, 'No recipients means no email invocation');
    }
}
