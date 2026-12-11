/**
 * @description Backs resDocumentFieldCheck. Reads RES_Document_Field_Check__mdt rows for the record's object
 * (Contract / Quote), evaluates them against the record (and optionally its child records) and returns the
 * fields that are blank so users can fix them before generating documents from RES_Documents_Definition.
 *
 * Field paths in the metadata are validated against the schema before they are used in SOQL, so only
 * describe-derived tokens ever reach Database.query.
 */
public with sharing class RES_DocumentFieldCheckController {

    private static final Integer CHILD_LIMIT = 500;
    private static final Integer SAMPLE_SIZE = 5;

    // Custom metadata cannot be inserted in tests, so tests inject rows here.
    @TestVisible private static List<RES_Document_Field_Check__mdt> testConfigs;

    public class MissingField {
        @AuraEnabled public String label;
        @AuraEnabled public String path;
        @AuraEnabled public String section;
        @AuraEnabled public String severity;
        @AuraEnabled public String message;
        @AuraEnabled public String reason;
        @AuraEnabled public String childObject;
        @AuraEnabled public String fixOwner;
        @AuraEnabled public Boolean isLookup = false;
        @AuraEnabled public Integer blockedCount = 0;
        @AuraEnabled public Integer missingCount = 1;
        @AuraEnabled public Integer totalCount = 1;
        @AuraEnabled public List<Id> sampleRecordIds = new List<Id>();
    }

    public class CheckResult {
        @AuraEnabled public String objectName;
        @AuraEnabled public Integer checkedCount = 0;
        @AuraEnabled public List<MissingField> missing = new List<MissingField>();
        @AuraEnabled public List<String> configIssues = new List<String>();
    }

    /** A config row resolved against the schema. */
    private class Rule {
        RES_Document_Field_Check__mdt cfg;
        List<String> tokens;
        String leafLabel;
        String parentLabel;
        List<String> condTokens;
        Map<String, String> lookupLabels = new Map<String, String>();
        Map<String, String> lookupParents = new Map<String, String>();
    }

    /** Result of walking a path on a record. */
    private class Walk {
        Object value;
        String brokenLookupPath; // path up to the intermediate lookup that is empty, e.g. CompanySigned
    }

    @AuraEnabled(cacheable=false)
    public static CheckResult checkRecord(Id recordId) {
        CheckResult res = new CheckResult();
        if (recordId == null) {
            return res;
        }
        try {
            Schema.SObjectType rootType = recordId.getSobjectType();
            res.objectName = rootType.getDescribe().getName();

            List<RES_Document_Field_Check__mdt> configs = testConfigs != null ? testConfigs : [
                SELECT MasterLabel, Root_Object__c, Field_Path__c, Child_Object__c, Child_Lookup_Field__c, Field_Label__c,
                       Section__c, Message__c, Severity__c, Fix_Owner__c, Condition_Path__c, Condition_Operator__c,
                       Condition_Value__c
                FROM RES_Document_Field_Check__mdt
                WHERE Active__c = true AND Root_Object__c = :res.objectName
                ORDER BY Section__c ASC, MasterLabel ASC
            ];

            // Group rules by the object they are evaluated on (root itself or a child object + lookup).
            Map<String, List<Rule>> rulesByTarget = new Map<String, List<Rule>>();
            Map<String, Schema.SObjectType> targetTypes = new Map<String, Schema.SObjectType>();
            for (RES_Document_Field_Check__mdt cfg : configs) {
                Boolean isChild = String.isNotBlank(cfg.Child_Object__c);
                Schema.SObjectType targetType = rootType;
                String lookup;
                if (isChild) {
                    targetType = Schema.getGlobalDescribe().get(cfg.Child_Object__c);
                    if (targetType == null) {
                        res.configIssues.add(cfg.MasterLabel + ': unknown child object ' + cfg.Child_Object__c);
                        continue;
                    }
                    lookup = resolveLookup(targetType, cfg.Child_Lookup_Field__c, rootType);
                    if (lookup == null) {
                        res.configIssues.add(cfg.MasterLabel + ': Child Lookup Field "' + cfg.Child_Lookup_Field__c
                            + '" is not a lookup to ' + res.objectName + ' on ' + cfg.Child_Object__c);
                        continue;
                    }
                }
                Rule r = buildRule(cfg, targetType, res.configIssues);
                if (r == null) {
                    continue;
                }
                String key = isChild ? cfg.Child_Object__c + '|' + lookup : '';
                if (!rulesByTarget.containsKey(key)) {
                    rulesByTarget.put(key, new List<Rule>());
                    targetTypes.put(key, targetType);
                }
                rulesByTarget.get(key).add(r);
            }

            for (String key : rulesByTarget.keySet()) {
                List<Rule> rules = rulesByTarget.get(key);
                Boolean isChild = key != '';
                String whereClause = 'Id = :recordId';
                if (isChild) {
                    whereClause = key.substringAfter('|') + ' = :recordId';
                }
                List<SObject> records = Database.query(buildQuery(targetTypes.get(key), rules, whereClause));
                evaluate(rules, records, isChild, res);
            }
            res.checkedCount = countChecked(rulesByTarget);
            res.missing = errorsFirst(res.missing);
        } catch (Exception e) {
            throw new AuraHandledException('Unable to run the document field check: ' + e.getMessage());
        }
        return res;
    }

    // ------------------------------------------------------------------ rule resolution

    private static Rule buildRule(RES_Document_Field_Check__mdt cfg, Schema.SObjectType type, List<String> issues) {
        Rule r = new Rule();
        r.cfg = cfg;
        r.tokens = cfg.Field_Path__c.trim().split('\\.');
        String err = validatePath(type, r.tokens, r);
        if (err != null) {
            issues.add(cfg.MasterLabel + ': ' + err);
            return null;
        }
        if (String.isNotBlank(cfg.Condition_Path__c)) {
            r.condTokens = cfg.Condition_Path__c.trim().split('\\.');
            err = validatePath(type, r.condTokens, null);
            if (err != null) {
                issues.add(cfg.MasterLabel + ' (condition): ' + err);
                return null;
            }
        }
        return r;
    }

    /** Returns an error string, or null when the path is valid and readable by the running user. */
    private static String validatePath(Schema.SObjectType start, List<String> tokens, Rule capture) {
        Schema.SObjectType current = start;
        for (Integer i = 0; i < tokens.size(); i++) {
            Schema.DescribeSObjectResult d = current.getDescribe();
            String token = tokens[i];
            Boolean last = i == tokens.size() - 1;
            if (last) {
                Schema.SObjectField f = d.fields.getMap().get(token);
                if (f == null) {
                    return 'field ' + token + ' not found on ' + d.getName();
                }
                Schema.DescribeFieldResult fd = f.getDescribe();
                if (!fd.isAccessible()) {
                    return 'no read access to ' + d.getName() + '.' + token + ' (cannot be verified)';
                }
                if (capture != null) {
                    capture.leafLabel = fd.getLabel();
                    capture.parentLabel = d.getLabel();
                }
            } else {
                Schema.SObjectType next = null;
                for (Schema.SObjectField f : d.fields.getMap().values()) {
                    Schema.DescribeFieldResult fd = f.getDescribe();
                    if (fd.getType() == Schema.DisplayType.REFERENCE && fd.getRelationshipName() != null
                        && fd.getRelationshipName().equalsIgnoreCase(token) && !fd.getReferenceTo().isEmpty()) {
                        next = fd.getReferenceTo()[0];
                        if (capture != null) {
                            String prefix = String.join(slice(tokens, i + 1), '.');
                            capture.lookupLabels.put(prefix, fd.getLabel());
                            capture.lookupParents.put(prefix, d.getLabel());
                        }
                        break;
                    }
                }
                if (next == null) {
                    return 'relationship ' + token + ' not found on ' + d.getName();
                }
                current = next;
            }
        }
        return null;
    }

    private static List<String> slice(List<String> src, Integer count) {
        List<String> out = new List<String>();
        for (Integer i = 0; i < count; i++) {
            out.add(src[i]);
        }
        return out;
    }

    private static String resolveLookup(Schema.SObjectType child, String fieldName, Schema.SObjectType parent) {
        if (String.isBlank(fieldName)) {
            return null;
        }
        Schema.SObjectField f = child.getDescribe().fields.getMap().get(fieldName.trim());
        if (f == null) {
            return null;
        }
        Schema.DescribeFieldResult fd = f.getDescribe();
        return fd.getReferenceTo().contains(parent) ? fd.getName() : null;
    }

    // ------------------------------------------------------------------ query + evaluation

    private static String buildQuery(Schema.SObjectType type, List<Rule> rules, String whereClause) {
        Set<String> paths = new Set<String>{ 'Id' };
        for (Rule r : rules) {
            paths.add(r.cfg.Field_Path__c.trim());
            if (r.condTokens != null) {
                paths.add(r.cfg.Condition_Path__c.trim());
            }
        }
        return 'SELECT ' + String.join(new List<String>(paths), ', ') + ' FROM ' + type.getDescribe().getName()
            + ' WHERE ' + whereClause + ' LIMIT ' + CHILD_LIMIT;
    }

    private static void evaluate(List<Rule> rules, List<SObject> records, Boolean isChild, CheckResult res) {
        // One item per empty lookup (e.g. "Company Signed By") instead of one row per dependent field.
        Map<String, MissingField> lookupItems = new Map<String, MissingField>();
        Map<String, Rule> lookupOwner = new Map<String, Rule>();
        Map<String, Set<String>> lookupBlocked = new Map<String, Set<String>>();
        List<MissingField> lookupOrder = new List<MissingField>();
        for (Rule r : rules) {
            MissingField mf = null;
            Integer applicable = 0;
            for (SObject rec : records) {
                if (r.condTokens != null && !conditionMet(r, rec)) {
                    continue;
                }
                applicable++;
                Walk w = walk(rec, r.tokens);
                if (w.brokenLookupPath != null) {
                    String lk = w.brokenLookupPath;
                    MissingField li = lookupItems.get(lk);
                    if (li == null) {
                        li = toMissing(r, isChild);
                        li.isLookup = true;
                        li.section = r.lookupParents.get(lk);
                        li.path = lk;
                        li.label = r.lookupLabels.containsKey(lk) ? r.lookupLabels.get(lk) : lk;
                        li.message = 'Select "' + li.label + '" on the ' + r.lookupParents.get(lk) + ' record.';
                        li.missingCount = 0;
                        lookupItems.put(lk, li);
                        lookupOwner.put(lk, r);
                        lookupBlocked.put(lk, new Set<String>());
                        lookupOrder.add(li);
                    }
                    lookupBlocked.get(lk).add(r.cfg.Field_Path__c);
                    if (lookupOwner.get(lk) === r) {
                        li.missingCount++;
                        li.totalCount = applicable;
                        if (li.sampleRecordIds.size() < SAMPLE_SIZE) {
                            li.sampleRecordIds.add(rec.Id);
                        }
                    }
                    continue;
                }
                if (!isBlank(w.value)) {
                    continue;
                }
                if (mf == null) {
                    mf = toMissing(r, isChild);
                    mf.missingCount = 0;
                }
                mf.missingCount++;
                if (mf.sampleRecordIds.size() < SAMPLE_SIZE) {
                    mf.sampleRecordIds.add(rec.Id);
                }
            }
            if (mf != null) {
                mf.totalCount = applicable;
                res.missing.add(mf);
            }
        }
        for (MissingField li : lookupOrder) {
            li.blockedCount = lookupBlocked.get(li.path).size();
            res.missing.add(li);
        }
    }

    private static MissingField toMissing(Rule r, Boolean isChild) {
        MissingField mf = new MissingField();
        mf.label = String.isNotBlank(r.cfg.Field_Label__c) ? r.cfg.Field_Label__c : r.parentLabel + ': ' + cleanLabel(r.leafLabel);
        mf.path = r.cfg.Field_Path__c;
        mf.section = r.parentLabel; // group by the object the field lives on
        mf.severity = String.isNotBlank(r.cfg.Severity__c) ? r.cfg.Severity__c : 'Error';
        mf.message = r.cfg.Message__c;
        mf.childObject = isChild ? r.cfg.Child_Object__c : null;
        mf.fixOwner = r.cfg.Fix_Owner__c;
        return mf;
    }

    /** Formula fields built for document generation are labelled "Document X" / "Doc X"; show just "X". */
    private static String cleanLabel(String label) {
        if (label == null || label.containsIgnoreCase('image')) {
            return label; // image fields keep their Salesforce label as is
        }
        String cleaned = label.replaceFirst('(?i)^(document|doc)\\s+', '').trim();
        return String.isBlank(cleaned) ? label : cleaned;
    }

    private static Boolean conditionMet(Rule r, SObject rec) {
        Object v = walk(rec, r.condTokens).value;
        String op = r.cfg.Condition_Operator__c;
        if (op == 'Is Blank') {
            return isBlank(v);
        }
        if (op == 'Is Not Blank') {
            return !isBlank(v);
        }
        Boolean equal = v != null && String.valueOf(v).equalsIgnoreCase(r.cfg.Condition_Value__c == null ? '' : r.cfg.Condition_Value__c.trim());
        return op == 'Not Equals' ? !equal : equal;
    }

    private static Walk walk(SObject rec, List<String> tokens) {
        Walk w = new Walk();
        SObject current = rec;
        for (Integer i = 0; i < tokens.size() - 1; i++) {
            current = current.getSObject(tokens[i]);
            if (current == null) {
                w.brokenLookupPath = String.join(slice(tokens, i + 1), '.');
                return w;
            }
        }
        w.value = current.get(tokens[tokens.size() - 1]);
        return w;
    }

    private static Boolean isBlank(Object v) {
        if (v == null) {
            return true;
        }
        // 0 and false are real values; only null / empty text count as missing
        return v instanceof String && String.isBlank((String) v);
    }

    private static Integer countChecked(Map<String, List<Rule>> rulesByTarget) {
        Integer n = 0;
        for (List<Rule> l : rulesByTarget.values()) {
            n += l.size();
        }
        return n;
    }

    /** Errors first, otherwise keeps the configured order. */
    private static List<MissingField> errorsFirst(List<MissingField> all) {
        List<MissingField> errors = new List<MissingField>();
        List<MissingField> others = new List<MissingField>();
        for (MissingField m : all) {
            if (m.severity == 'Error') {
                errors.add(m);
            } else {
                others.add(m);
            }
        }
        errors.addAll(others);
        return errors;
    }
}