/**
 * Runs the duplicate rules (Datacloud.FindDuplicates) for lead conversion without applying the running user's sharing
 * (DIR-2588 / UAT lead "Test Copperline").
 *
 * The Account duplicate rules themselves bypass sharing, so a new Account that duplicates a record the user cannot see is
 * blocked. If the lookup that decides which existing Account a lead is converted into respected sharing, it would find
 * nothing, the conversion would try to create a new Account and the duplicate rule would reject it ("Duplicate account
 * already exists"). Matching must see the same records the duplicate rule sees; RES_LeadConvertExecutor then attaches the
 * lead to the matched Account.
 */
public without sharing class RES_DuplicateFinder {

    public static List<Datacloud.FindDuplicatesResult> find(List<SObject> records) {
        return Datacloud.FindDuplicates.findDuplicates(records);
    }
}
