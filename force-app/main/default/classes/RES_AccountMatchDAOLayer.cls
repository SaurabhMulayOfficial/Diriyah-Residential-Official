/**
 * Account lookups used to decide which existing Account a Lead is converted into (DIR-2588).
 * Runs without sharing: the matched Account can be one the converting user cannot see (for example a Commercial Leasing
 * Account matched by a Residential specialist's lead), and it must still be found and used.
 */
public without sharing class RES_AccountMatchDAOLayer extends RES_BaseDAOLayer {

    protected override String getSObjectName() {
        return 'Account';
    }

    /** Person / Business type of the matched Accounts. */
    public Map<Id, Account> getAccountTypesByIds(Set<Id> accountIds) {
        return query('SELECT Id, IsPersonAccount FROM Account WHERE Id IN :accountIds', accountIds);
    }

    /** Name and Person / Business type of the matched Accounts (DIR-2403: leasing conversion messages). */
    public Map<Id, Account> getAccountNamesAndTypesByIds(Set<Id> accountIds) {
        return query('SELECT Id, Name, IsPersonAccount FROM Account WHERE Id IN :accountIds', accountIds);
    }

    private Map<Id, Account> query(String soql, Set<Id> accountIds) {
        Map<Id, Account> accountMap = new Map<Id, Account>();
        if (accountIds == null || accountIds.isEmpty()) {
            return accountMap;
        }
        Map<String, Object> bindVars = new Map<String, Object>();
        bindVars.put('accountIds', accountIds);
        for (SObject record : executeQuery(soql, '', false, bindVars, AccessLevel.SYSTEM_MODE)) {
            accountMap.put(record.Id, (Account) record);
        }
        return accountMap;
    }
}
