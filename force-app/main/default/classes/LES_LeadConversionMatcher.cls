/**
 * DIR-2403 - decides which existing Account / Contact a Commercial Leasing (LES_*) lead is converted into.
 *
 *   - An existing Account is found with the Account duplicate rules (the same rules that block creating a duplicate),
 *     by running them against an Account built from the Lead (Name, Phone, Website, CR, VAT).
 *   - Matched Person Account  -> ignored: a new Account and Contact are created.
 *   - Matched Company Account -> reused. If one of its Contacts is the same person (same Mobile or Email) that Contact
 *     is reused as well, otherwise a new Contact is created on the matched Account.
 *   - No Account match        -> a new Account and Contact are created (no matching of Contacts by mobile alone).
 *   - A matched Account / Contact the converting user cannot read -> no target, an error message is returned instead
 *     (conversion would otherwise fail with an access error).
 *
 * Residential leads keep using RES_LeadConversionHandler.resolveConversionTargets.
 */
public with sharing class LES_LeadConversionMatcher {

    private static final String COMPANY_ACCOUNT_RT = 'RES_Company';
    private static final Integer DUPLICATE_BATCH_SIZE = 50;

    public class Target {
        public Id accountId;
        public String accountName; // name of the matched existing Account (for messages)
        public Id contactId;
        public String error;
    }

    public static Boolean isLeasingLead(Lead l) {
        return l != null && l.RecordType != null && l.RecordType.DeveloperName != null
            && l.RecordType.DeveloperName.startsWith('LES_');
    }

    public static Map<Id, Target> resolve(List<Lead> leads) {
        Map<Id, Target> targets = new Map<Id, Target>();
        if (leads == null || leads.isEmpty()) {
            return targets;
        }
        for (Lead l : leads) {
            targets.put(l.Id, new Target());
        }

        List<Lead> details = new RES_LeadDAOLayer().getLeadsForAccountMatching(targets.keySet());

        Map<Id, Id> leadToAccountId = findMatchingAccounts(details);
        if (leadToAccountId.isEmpty()) {
            return targets;
        }

        Map<Id, Account> accounts = new RES_AccountDAOLayer().getAccountNamesAndTypesByIds(new Set<Id>(leadToAccountId.values()));

        Set<Id> companyAccountIds = new Set<Id>();
        for (Account a : accounts.values()) {
            if (a.IsPersonAccount != true) {
                companyAccountIds.add(a.Id);
            }
        }
        if (companyAccountIds.isEmpty()) {
            return targets; // only Person Accounts matched: new Account and Contact
        }

        Map<Id, List<Contact>> contactsByAccount = new RES_ContactDAOLayer().getContactsForMatchingByAccountIds(companyAccountIds);

        Map<Id, Lead> leadById = new Map<Id, Lead>(details);
        Map<Id, Id> leadToContactId = new Map<Id, Id>();
        for (Id leadId : leadToAccountId.keySet()) {
            Id accountId = leadToAccountId.get(leadId);
            if (!companyAccountIds.contains(accountId)) {
                continue;
            }
            Contact same = findSameContact(leadById.get(leadId), contactsByAccount.get(accountId));
            if (same != null) {
                leadToContactId.put(leadId, same.Id);
            }
        }

        Set<Id> toCheck = new Set<Id>(companyAccountIds);
        toCheck.addAll(leadToContactId.values());
        Set<Id> readable = readableRecordIds(toCheck);

        for (Id leadId : leadToAccountId.keySet()) {
            Id accountId = leadToAccountId.get(leadId);
            if (!companyAccountIds.contains(accountId)) {
                continue;
            }
            Target t = targets.get(leadId);
            if (!readable.contains(accountId)) {
                t.error = 'A matching company account (' + accounts.get(accountId).Name + ') already exists but you do not have access to it. '
                        + 'Please contact your administrator to convert this lead.';
                continue;
            }
            t.accountId = accountId;
            t.accountName = accounts.get(accountId).Name;
            Id contactId = leadToContactId.get(leadId);
            if (contactId != null) {
                if (readable.contains(contactId)) {
                    t.contactId = contactId;
                } else {
                    t.error = 'A matching contact already exists on the account (' + accounts.get(accountId).Name + ') but you do not have access to it. '
                            + 'Please contact your administrator to convert this lead.';
                    t.accountId = null;
                }
            }
        }
        return targets;
    }

    /** Runs the Account duplicate rules against an Account built from each Lead; returns Lead Id -> matched Account Id. */
    private static Map<Id, Id> findMatchingAccounts(List<Lead> leads) {
        Map<Id, Id> result = new Map<Id, Id>();
        Schema.RecordTypeInfo companyRt = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get(COMPANY_ACCOUNT_RT);

        List<Lead> ordered = new List<Lead>();
        List<Account> probes = new List<Account>();
        for (Lead l : leads) {
            if (String.isBlank(l.Company)) {
                continue;
            }
            Account probe = new Account(
                Name = l.Company,
                Phone = l.Phone,
                Website = l.Website,
                RES_CR_number__c = l.RES_CR_Number__c,
                RES_VAT_Registration_Number__c = l.RES_VAT_Registration_Number__c,
                // the Lead address becomes the Account billing address on conversion; the standard Account duplicate rule uses it
                BillingStreet = l.Street,
                BillingCity = l.City,
                BillingState = l.State,
                BillingCountry = l.Country,
                BillingPostalCode = l.PostalCode
            );
            if (companyRt != null) {
                probe.RecordTypeId = companyRt.getRecordTypeId();
            }
            ordered.add(l);
            probes.add(probe);
        }

        for (Integer start = 0; start < probes.size(); start += DUPLICATE_BATCH_SIZE) {
            Integer finish = Math.min(start + DUPLICATE_BATCH_SIZE, probes.size());
            List<SObject> chunk = new List<SObject>();
            for (Integer i = start; i < finish; i++) {
                chunk.add(probes[i]);
            }
            List<Datacloud.FindDuplicatesResult> found;
            try {
                found = Datacloud.FindDuplicates.findDuplicates(chunk);
            } catch (Exception ex) {
                System.debug(LoggingLevel.ERROR, 'Account duplicate check failed: ' + ex.getMessage());
                continue;
            }
            for (Integer i = 0; i < found.size(); i++) {
                Id matched = firstAccountMatch(found[i]);
                if (matched != null) {
                    result.put(ordered[start + i].Id, matched);
                }
            }
        }
        return result;
    }

    private static Id firstAccountMatch(Datacloud.FindDuplicatesResult res) {
        if (res == null || !res.isSuccess()) {
            return null;
        }
        for (Datacloud.DuplicateResult dup : res.getDuplicateResults()) {
            for (Datacloud.MatchResult mr : dup.getMatchResults()) {
                if (!mr.isSuccess()) {
                    continue;
                }
                for (Datacloud.MatchRecord rec : mr.getMatchRecords()) {
                    SObject r = rec.getRecord();
                    if (r.getSObjectType() == Account.SObjectType) {
                        return (Id) r.get('Id');
                    }
                }
            }
        }
        return null;
    }

    /** "Same contact" = a Contact on the matched Account with the same Mobile or the same Email as the Lead. */
    private static Contact findSameContact(Lead l, List<Contact> candidates) {
        if (l == null || candidates == null) {
            return null;
        }
        for (Contact c : candidates) {
            Boolean sameMobile = String.isNotBlank(l.MobilePhone) && l.MobilePhone == c.MobilePhone;
            Boolean sameEmail = String.isNotBlank(l.Email) && String.isNotBlank(c.Email) && l.Email.equalsIgnoreCase(c.Email);
            if (sameMobile || sameEmail) {
                return c;
            }
        }
        return null;
    }

    private static Set<Id> readableRecordIds(Set<Id> recordIds) {
        return new RES_UserDAOLayer().getReadableRecordIds(UserInfo.getUserId(), recordIds);
    }
}
