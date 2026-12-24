/**
 * Derives Quote.LES_Valid_To__c for Commercial Leasing quotes.
 *  - Insert : Valid To = today (creation date) + Valid For (Days) working days.
 *  - Update : when Valid For (Days) changes, the count restarts from the CURRENT Valid To
 *             (extension, no DOA approval). Valid To is never touched otherwise.
 *  - Extend By (Days): when given, adds that many working days to the current Valid To (or today if blank), then
 *    also adds it to Valid For (Days), which is the running total, and clears the field so the same
 *    number can be entered again to extend again. 0 or negative is ignored and cleared.
 * Working days come from Default Business Hours (Sun-Thu) via LES_AddWorkingDays.
 * Validity Status / banners are formula-driven, so nothing here locks or blocks the quote.
 * A Valid For (Days) of 0 means "expires today": Valid To = the base date. A negative value is ignored: Valid To is left as it was.
 */
public with sharing class LES_QuoteValidityService {
    private static final Set<String> COMMERCIAL_RT = new Set<String>{
        'LES_Government_Commercial_Leasing', 'LES_Non_Government_Commercial_Leasing'
    };

    public static void applyValidity(List<Quote> newQuotes, Map<Id, Quote> oldMap) {
        Map<Id, Schema.RecordTypeInfo> rtById = Schema.SObjectType.Quote.getRecordTypeInfosById();
        List<Quote> targets = new List<Quote>();
        List<LES_AddWorkingDays.Req> reqs = new List<LES_AddWorkingDays.Req>();
        for (Quote q : newQuotes) {
            Schema.RecordTypeInfo rt = rtById.get(q.RecordTypeId);
            if (rt == null || !COMMERCIAL_RT.contains(rt.getDeveloperName()) || (q.LES_Valid_For_Days__c == null && q.LES_Extend_By_Days__c == null)) {
                continue;
            }
            Quote old = oldMap == null ? null : oldMap.get(q.Id);
            Boolean extend = q.LES_Extend_By_Days__c != null && q.LES_Extend_By_Days__c >= 1;
            if (q.LES_Extend_By_Days__c != null && !extend) {
                q.LES_Extend_By_Days__c = null; // 0 or negative: nothing to add, keep the field blank
            }
            Boolean forValidChanged = q.LES_Valid_For_Days__c != null
                && (old == null || q.LES_Valid_For_Days__c != old.LES_Valid_For_Days__c);
            if (!extend && !forValidChanged) {
                continue;
            }
            // Both count when both are entered: Valid For (if changed) + Extend By (if given)
            Decimal days = (forValidChanged ? q.LES_Valid_For_Days__c : 0) + (extend ? q.LES_Extend_By_Days__c : 0);
            LES_AddWorkingDays.Req r = new LES_AddWorkingDays.Req();
            r.baseDate = (old != null && old.LES_Valid_To__c != null) ? old.LES_Valid_To__c : Date.today();
            r.workingDays = Integer.valueOf(days);
            if (r.workingDays < 0) {
                continue; // negative: leave Valid To unchanged
            }
            if (extend) {
                // Valid For is the running total of validity days: add the extension to it
                q.LES_Valid_For_Days__c = (q.LES_Valid_For_Days__c == null ? 0 : q.LES_Valid_For_Days__c)
                    + q.LES_Extend_By_Days__c;
            }
            targets.add(q);
            reqs.add(r);
        }
        if (targets.isEmpty()) {
            return;
        }
        List<Date> results = LES_AddWorkingDays.add(reqs);
        for (Integer i = 0; i < targets.size(); i++) {
            targets[i].LES_Valid_To__c = results[i];
            targets[i].LES_Extend_By_Days__c = null;
        }
    }
}