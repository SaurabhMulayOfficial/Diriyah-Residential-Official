/**
 * Derives Quote.LES_Valid_To__c for Commercial Leasing quotes.
 *  - Insert : Valid To = today (creation date) + Valid For (Days) working days.
 *  - Update : when Valid For (Days) changes, the count restarts from the CURRENT Valid To
 *             (extension, no DOA approval). Valid To is never touched otherwise.
 * Working days come from Default Business Hours (Sun-Thu) via LES_AddWorkingDays.
 * Validity Status / banners are formula-driven, so nothing here locks or blocks the quote.
 * A Valid For (Days) below 1 is ignored: Valid To is left as it was.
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
            if (rt == null || !COMMERCIAL_RT.contains(rt.getDeveloperName()) || q.LES_Valid_For_Days__c == null) {
                continue;
            }
            Quote old = oldMap == null ? null : oldMap.get(q.Id);
            if (old != null && q.LES_Valid_For_Days__c == old.LES_Valid_For_Days__c) {
                continue;
            }
            LES_AddWorkingDays.Req r = new LES_AddWorkingDays.Req();
            r.baseDate = (old != null && old.LES_Valid_To__c != null) ? old.LES_Valid_To__c : Date.today();
            r.workingDays = Integer.valueOf(q.LES_Valid_For_Days__c);
            if (r.workingDays < 1) {
                continue; // not a valid number of days: leave Valid To unchanged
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
        }
    }
}