/**
 * Unit tests for RES_MyApprovalsService / RES_MyApprovalsController.
 * ApprovalWorkItem rows cannot be created by DML, so tests cover assignee resolution,
 * validation, scoping and the (empty-result) query paths.
 */
@isTest
private class RES_MyApprovalsServiceTest {

    @isTest
    static void resolveAssigneeIds_includesUserDirectAndNestedGroups() {
        User u = [SELECT Id FROM User WHERE Id = :UserInfo.getUserId()];
        Group innerGrp = new Group(Name = 'AWI Inner', DeveloperName = 'AWI_Inner', Type = 'Regular');
        Group outerGrp = new Group(Name = 'AWI Outer', DeveloperName = 'AWI_Outer', Type = 'Regular');
        Group queue = new Group(Name = 'AWI Queue', DeveloperName = 'AWI_Queue', Type = 'Queue');
        insert new List<Group>{ innerGrp, outerGrp, queue };

        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert new List<GroupMember>{
                new GroupMember(GroupId = innerGrp.Id, UserOrGroupId = u.Id),
                new GroupMember(GroupId = outerGrp.Id, UserOrGroupId = innerGrp.Id),
                new GroupMember(GroupId = queue.Id, UserOrGroupId = outerGrp.Id)
            };
        }

        Test.startTest();
        Set<Id> ids = RES_MyApprovalsService.resolveAssigneeIds(u.Id);
        Test.stopTest();

        System.assert(ids.contains(u.Id), 'user itself');
        System.assert(ids.contains(innerGrp.Id), 'direct group');
        System.assert(ids.contains(outerGrp.Id), 'nested group');
        System.assert(ids.contains(queue.Id), 'queue via nested group');
    }

    @isTest
    static void getMyApprovals_recordContext_resolvesObjectFromKeyPrefix() {
        Account a = new Account(Name = 'AWI Test');
        insert a;

        RES_MyApprovalsService.ApprovalResult r = RES_MyApprovalsController.getMyApprovals(a.Id, null, null);

        System.assertEquals('Account', r.objectName);
        System.assertEquals(RES_MyApprovalsService.SCOPE_RECORD, r.scope);
        System.assert(r.hasRecordContext);
        System.assertNotEquals(null, r.items);
    }

    @isTest
    static void getMyApprovals_objectAndAllScopes() {
        RES_MyApprovalsService.ApprovalResult obj = RES_MyApprovalsController.getMyApprovals(null, 'Contract', null);
        System.assertEquals(RES_MyApprovalsService.SCOPE_OBJECT, obj.scope);
        System.assertEquals('Contract', obj.objectName);

        RES_MyApprovalsService.ApprovalResult all = RES_MyApprovalsController.getMyApprovals(null, null, null);
        System.assertEquals(RES_MyApprovalsService.SCOPE_ALL, all.scope);

        // RECORD scope without a record degrades gracefully
        RES_MyApprovalsService.ApprovalResult degraded = RES_MyApprovalsController.getMyApprovals(null, 'Contract', 'RECORD');
        System.assertEquals(RES_MyApprovalsService.SCOPE_OBJECT, degraded.scope);
    }

    @isTest
    static void submitDecision_validation() {
        Id fakeId = '9jR000000000001AAA';

        System.assertEquals('Decision must be Approve or Reject.',
            RES_MyApprovalsController.submitDecision(fakeId, 'Maybe', 'x').message);
        System.assertEquals('A comment is required when rejecting.',
            RES_MyApprovalsController.submitDecision(fakeId, 'Reject', '  ').message);
        System.assertEquals('No approval work item was provided.',
            RES_MyApprovalsController.submitDecision(null, 'Approve', null).message);
    }

    @isTest
    static void submitDecision_notEligible_isRejectedBeforeFlowRuns() {
        RES_MyApprovalsService.assigneeIdsOverride = new Set<Id>{ UserInfo.getUserId() };
        RES_MyApprovalsService.DecisionResult r =
            RES_MyApprovalsController.submitDecision('9jR000000000001AAA', 'Approve', 'ok');
        System.assertEquals(false, r.isSuccess);
        System.assert(r.message.contains('no longer pending or is not assigned to you'));
    }

    @isTest
    static void normalizeDecision_variants() {
        System.assertEquals('Approve', RES_MyApprovalsService.normalizeDecision(' approved '));
        System.assertEquals('Reject', RES_MyApprovalsService.normalizeDecision('REJECT'));
        System.assertEquals(null, RES_MyApprovalsService.normalizeDecision(null));
    }

    private static ApprovalWorkItem buildItem(Id relatedId, Datetime sla, Id assignedTo) {
        ApprovalWorkItem w = (ApprovalWorkItem) Schema.getGlobalDescribe().get('ApprovalWorkItem').newSObject();
        w.put('RelatedRecordId', relatedId);
        w.put('RelatedRecordObjectName', 'Account');
        w.put('ApprovalConditionName', 'Approval Sent to Sales Director');
        w.put('AssignedToId', assignedTo);
        w.put('RES_Approval_Request_Remarks__c', 'Please review');
        w.put('RES_SLA_End_Date__c', sla);
        return w;
    }

    @isTest
    static void getMyApprovals_mapsWorkItemsToCards() {
        Account a = new Account(Name = 'Card Account');
        insert a;
        RES_MyApprovalsService.workItemsOverride = new List<ApprovalWorkItem>{
            buildItem(a.Id, Datetime.now().addDays(-1), UserInfo.getUserId()),
            buildItem(a.Id, null, a.Id)
        };

        RES_MyApprovalsService.ApprovalResult r = RES_MyApprovalsController.getMyApprovals(a.Id, null, 'OBJECT');

        System.assertEquals(2, r.items.size());
        System.assertEquals('Card Account', r.items[0].relatedRecordName);
        System.assertEquals('Account', r.items[0].relatedObjectName);
        System.assertEquals(true, r.items[0].isOverdue);
        System.assertEquals(false, r.items[0].assignedViaGroup);
        System.assertEquals(true, r.items[1].assignedViaGroup);
        System.assertEquals(false, r.items[1].isOverdue);
    }

    @isTest
    static void submitDecision_flowOutcomes() {
        RES_MyApprovalsService.eligibleOverride = new List<ApprovalWorkItem>{ buildItem(null, null, UserInfo.getUserId()) };
        Id fakeId = '9jR000000000001AAA';

        RES_MyApprovalsService.flowResultOverride = new Map<String, Object>{ 'isSuccess' => true };
        RES_MyApprovalsService.DecisionResult ok = RES_MyApprovalsController.submitDecision(fakeId, 'Approve', null);
        System.assertEquals(true, ok.isSuccess);
        System.assertEquals('Approved successfully.', ok.message);

        RES_MyApprovalsService.flowResultOverride = new Map<String, Object>{ 'isSuccess' => false, 'message' => 'Flow said no' };
        RES_MyApprovalsService.DecisionResult bad = RES_MyApprovalsController.submitDecision(fakeId, 'Reject', 'reason');
        System.assertEquals(false, bad.isSuccess);
        System.assertEquals('Flow said no', bad.message);

        RES_MyApprovalsService.flowResultOverride = new Map<String, Object>{ 'isSuccess' => false };
        System.assertEquals('The decision could not be processed.',
            RES_MyApprovalsController.submitDecision(fakeId, 'Reject', 'reason').message);
    }

    @isTest
    static void submitDecision_realFlowFaultIsReportedNotThrown() {
        RES_MyApprovalsService.eligibleOverride = new List<ApprovalWorkItem>{ buildItem(null, null, UserInfo.getUserId()) };
        RES_MyApprovalsService.DecisionResult r =
            RES_MyApprovalsController.submitDecision('9jR000000000001AAA', 'Approve', 'ok');
        System.assertEquals(false, r.isSuccess);
        System.assertNotEquals(null, r.message);
    }

    @isTest
    static void controller_exceptionPathsBecomeAuraExceptions() {
        RES_MyApprovalsController.forceExceptionForTests = true;
        try {
            RES_MyApprovalsController.getMyApprovals(null, null, null);
            System.assert(false, 'expected exception');
        } catch (AuraHandledException e) {
            System.assert(true);
        }
        try {
            RES_MyApprovalsController.submitDecision(null, null, null);
            System.assert(false, 'expected exception');
        } catch (AuraHandledException e) {
            System.assert(true);
        }
    }

    @isTest
    static void daoQueries_runWithoutError() {
        Set<Id> ids = new Set<Id>{ UserInfo.getUserId() };
        RES_ApprovalWorkItemDAOLayer dao = new RES_ApprovalWorkItemDAOLayer();
        System.assertEquals(0, dao.getAssignedWorkItems(null, null, null, null).size());
        dao.getAssignedWorkItems(ids, null, null, 10);
        dao.getAssignedWorkItems(ids, 'Contract', null, 10);
        dao.getAssignedWorkItems(ids, 'Contract', UserInfo.getUserId(), 10);
        System.assertEquals(0, dao.getAssignedWorkItemById(null, ids).size());
        System.assertEquals(0, dao.getAssignedWorkItemById('9jR000000000001AAA', ids).size());

        RES_GroupMemberDAOLayer gm = new RES_GroupMemberDAOLayer();
        System.assertEquals(0, gm.getParentGroupIds(null).size());
        gm.getParentGroupIds(ids);

        RES_GroupDAOLayer g = new RES_GroupDAOLayer();
        System.assertEquals(0, g.getRoleGroupIds(null, null).size());

        RES_UserRoleDAOLayer roles = new RES_UserRoleDAOLayer();
        System.assertEquals(0, roles.getRoleAndAncestorIds(null).size());
    }

    @isTest
    static void roleGroups_resolvedForUserWithRole() {
        UserRole parent = new UserRole(Name = 'AWI Parent Role', DeveloperName = 'AWI_Parent_Role');
        insert parent;
        UserRole child = new UserRole(Name = 'AWI Child Role', DeveloperName = 'AWI_Child_Role', ParentRoleId = parent.Id);
        insert child;
        Profile p = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1];
        User u = new User(Alias = 'awi1', Email = 'awi1@example.com', Username = 'awi1' + System.currentTimeMillis() + '@example.com',
            LastName = 'Tester', ProfileId = p.Id, UserRoleId = child.Id, TimeZoneSidKey = 'GMT',
            LocaleSidKey = 'en_US', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
        insert u;

        Set<Id> ids;
        System.runAs(u) {
            ids = RES_MyApprovalsService.resolveAssigneeIds(u.Id);
        }
        System.assert(ids.contains(u.Id));
        Set<Id> chain = new RES_UserRoleDAOLayer().getRoleAndAncestorIds(child.Id);
        System.assert(chain.contains(parent.Id) && chain.contains(child.Id));
    }

    // ------------------------------------------------------------ picker + bulk

    @isTest
    static void getPickerConfig_listsOnlyApprovalObjectsWithCounts() {
        RES_MyApprovalsService.assigneeIdsOverride = new Set<Id>{ UserInfo.getUserId() };
        RES_MyApprovalsService.countsOverride = new Map<String, Integer>{ 'Contract' => 4 };

        RES_MyApprovalsService.PickerConfig cfg = RES_MyApprovalsController.getPickerConfig();

        System.assertEquals(RES_MyApprovalsService.BULK_BATCH_SIZE, cfg.batchSize);
        System.assertEquals(RES_MyApprovalsService.BULK_MAX_SELECTION, cfg.maxSelection);
        Set<String> values = new Set<String>();
        for (RES_MyApprovalsService.ObjectOption o : cfg.objects) {
            values.add(o.value);
            System.assert(RES_MyApprovalsService.APPROVAL_OBJECTS.contains(o.value));
            if (o.value == 'Contract') {
                System.assertEquals(4, o.pendingCount);
            }
        }
        System.assert(values.contains('Contract'));
        System.assert(!values.contains('Account'));
    }

    @isTest
    static void getPickerConfig_queriesCountsWhenNoOverride() {
        RES_MyApprovalsService.assigneeIdsOverride = new Set<Id>{ UserInfo.getUserId() };
        System.assertNotEquals(null, RES_MyApprovalsService.getPickerConfig().objects);
    }

    @isTest
    static void submitBulkDecision_validation() {
        List<Id> ids = new List<Id>{ '9jR000000000001AAA' };
        System.assertEquals('Decision must be Approve or Reject.',
            RES_MyApprovalsController.submitBulkDecision(ids, 'Maybe', 'x').message);
        System.assertEquals('A comment is required when rejecting.',
            RES_MyApprovalsController.submitBulkDecision(ids, 'Reject', ' ').message);
        System.assertEquals('No approval work items were provided.',
            RES_MyApprovalsController.submitBulkDecision(new List<Id>(), 'Approve', null).message);
    }

    @isTest
    static void submitBulkDecision_overBatchSize_isRefused() {
        List<Id> ids = new List<Id>();
        for (Integer i = 0; i <= RES_MyApprovalsService.BULK_BATCH_SIZE; i++) {
            ids.add((Id) ('9jR0000000' + String.valueOf(10000 + i) + 'AAA'));
        }
        RES_MyApprovalsService.BulkDecisionResult r = RES_MyApprovalsController.submitBulkDecision(ids, 'Approve', null);
        System.assertEquals(0, r.results.size());
        System.assert(r.message.contains('at most ' + RES_MyApprovalsService.BULK_BATCH_SIZE));
    }

    @isTest
    static void submitBulkDecision_notEligible_isReportedPerItem() {
        RES_MyApprovalsService.assigneeIdsOverride = new Set<Id>{ UserInfo.getUserId() };
        RES_MyApprovalsService.BulkDecisionResult r =
            RES_MyApprovalsController.submitBulkDecision(new List<Id>{ '9jR000000000001AAA' }, 'Approve', null);
        System.assertEquals(1, r.results.size());
        System.assertEquals(1, r.failureCount);
        System.assertEquals(0, r.successCount);
        System.assert(r.results[0].message.contains('not assigned to you'));
    }

    @isTest
    static void submitBulkDecision_eligible_flowSuccessAndFailure() {
        RES_MyApprovalsService.assigneeIdsOverride = new Set<Id>{ UserInfo.getUserId() };
        Id wid = '9jR000000000001AAA';
        RES_MyApprovalsService.bulkEligibleOverride = new List<ApprovalWorkItem>{ (ApprovalWorkItem) JSON.deserialize('{"Id":"' + wid + '"}', ApprovalWorkItem.class) };

        RES_MyApprovalsService.flowResultOverride = new Map<String, Object>{ 'isSuccess' => true };
        RES_MyApprovalsService.BulkDecisionResult ok =
            RES_MyApprovalsController.submitBulkDecision(new List<Id>{ wid }, 'Approve', null);
        System.assertEquals(1, ok.successCount);
        System.assertEquals('1 of 1 approved.', ok.message);

        RES_MyApprovalsService.flowResultOverride = new Map<String, Object>{ 'isSuccess' => false, 'message' => 'boom' };
        RES_MyApprovalsService.BulkDecisionResult bad =
            RES_MyApprovalsController.submitBulkDecision(new List<Id>{ wid }, 'Reject', 'no');
        System.assertEquals(1, bad.failureCount);
        System.assertEquals('boom', bad.results[0].message);
    }

    @isTest
    static void controller_pickerAndBulk_wrapExceptions() {
        RES_MyApprovalsController.forceExceptionForTests = true;
        try { RES_MyApprovalsController.getPickerConfig(); System.assert(false); } catch (AuraHandledException e) { System.assert(true); }
        try { RES_MyApprovalsController.submitBulkDecision(null, 'Approve', null); System.assert(false); } catch (AuraHandledException e) { System.assert(true); }
    }
}
