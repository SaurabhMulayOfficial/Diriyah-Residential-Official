/**
 * Runs Database.convertLead for RES_LeadConversionQueueable / LES_LeadConversionService (DIR-2588).
 *
 * A lead whose existing Account / Contact was matched by the duplicate rules is always converted into that record
 * (the CR number is unique, so a second Account cannot be created). Sharing can hide that record from the converting
 * user - for example a Residential specialist converting a lead that matches a Commercial Leasing Account - and a
 * user-mode conversion would then fail with an access error.
 *
 *   - target records the user can read (or no existing target)  -> converted in USER_MODE, as before
 *   - target records the user cannot read                       -> converted ignoring sharing (this class is "without sharing")
 *
 * The result list has the same order as the input list.
 */
public without sharing class RES_LeadConvertExecutor {

    public static List<Database.LeadConvertResult> convert(List<Database.LeadConvert> converts) {
        List<Database.LeadConvertResult> ordered = new List<Database.LeadConvertResult>();
        if (converts == null || converts.isEmpty()) {
            return ordered;
        }

        Set<Id> targetIds = new Set<Id>();
        for (Database.LeadConvert lc : converts) {
            if (lc.getAccountId() != null) {
                targetIds.add(lc.getAccountId());
            }
            if (lc.getContactId() != null) {
                targetIds.add(lc.getContactId());
            }
        }
        Set<Id> readable = new RES_UserDAOLayer().getReadableRecordIds(UserInfo.getUserId(), targetIds);

        List<Database.LeadConvert> userMode = new List<Database.LeadConvert>();
        List<Integer> userModeIndex = new List<Integer>();
        List<Database.LeadConvert> ignoringSharing = new List<Database.LeadConvert>();
        List<Integer> ignoringSharingIndex = new List<Integer>();
        for (Integer i = 0; i < converts.size(); i++) {
            Database.LeadConvert lc = converts[i];
            Boolean hiddenTarget = (lc.getAccountId() != null && !readable.contains(lc.getAccountId()))
                                || (lc.getContactId() != null && !readable.contains(lc.getContactId()));
            if (hiddenTarget) {
                ignoringSharing.add(lc);
                ignoringSharingIndex.add(i);
            } else {
                userMode.add(lc);
                userModeIndex.add(i);
            }
            ordered.add(null);
        }

        if (!userMode.isEmpty()) {
            List<Database.LeadConvertResult> results = Database.convertLead(userMode, false, AccessLevel.USER_MODE);
            for (Integer i = 0; i < results.size(); i++) {
                ordered[userModeIndex[i]] = results[i];
            }
        }
        if (!ignoringSharing.isEmpty()) {
            // system context + without sharing: the lead is attached to the existing Account the user cannot see
            List<Database.LeadConvertResult> results = Database.convertLead(ignoringSharing, false);
            for (Integer i = 0; i < results.size(); i++) {
                ordered[ignoringSharingIndex[i]] = results[i];
            }
        }
        return ordered;
    }
}
