/**
 * @description Backs resDocumentFieldCheck. Reads the active version of the RES_Documents_Definition context definition
 * (ContextMapping / ContextNodeMapping / ContextAttributeMapping / ContextAttrHydrationDetail), works out which
 * Contract / Quote fields feed document generation, and reports the ones that are blank on the current record
 * (and on its child records, e.g. ContractItemPrice / QuoteLineItem) so documents are not generated with gaps.
 *
 * No configuration is stored anywhere else: adding a mapping to the context definition adds it to the check.
 * Optional per-attribute tags in the context attribute Description: [optional] reports it as a Warning, [info] as information only,
 * [skip] leaves it out of the check.
 *
 * Paths are validated against the schema before they are used in SOQL, so only describe-derived tokens reach Database.query.
 *
 * Runs in system mode (without sharing, no field-level checks) so the readiness result does not depend on the user's
 * field permissions or record sharing. The only gate is that the user must be able to read the record they opened.
 */
public without sharing class RES_DocumentFieldCheckController {

    private static final String CONTEXT_DEFINITION = 'RES_Documents_Definition';
    private static final String PARENT_REFERENCE = 'ParentReference';
    private static final String TAG_OPTIONAL = '[optional]';
    private static final String TAG_SKIP = '[skip]';
    private static final String TAG_INFO = '[info]';
    // Filled by an integration, not by the user: a blank value is only reported as information (does not count as missing).
    private static final Set<String> INFO_LEAVES = new Set<String>{ 'res_document_total_amount_received__c' };
    private static final Integer CHILD_LIMIT = 500;
    private static final Integer SAMPLE_SIZE = 5;

    // Child-record applicability: Unit rows carry product / inventory / price-in-words data, Installment rows carry the payment schedule.
    private static final String FLAG_UNIT = 'RES_Unit_Check__c';
    private static final String FLAG_INSTALLMENT = 'RES_Installments_Check__c';
    private static final Set<String> PRODUCT_PARENTS = new Set<String>{ 'res_product__r', 'product2' };
    private static final Set<String> INSTALLMENT_LEAVES = new Set<String>{
        'res_document_installment_due_date__c', 'res_installment_percentage__c',
        'res_document_installment_condition_type__c', 'res_poc_percentage__c', 'res_installment_accumulative_payments__c',
        'res_sequence__c' // installment number (RES_QInstallment_Num / RES_Installment_Num)
    };
    private static final Set<String> PRICE_WORDS_LEAVES = new Set<String>{
        'res_price_in_words_arabic__c', 'res_price_in_words_english__c'
    };
    // Quote template blocks: {{#IF_RES_QUnit_Check}} ... and {{#IF_RES_QInstallments_Check}} ... on QuoteLineItem, by context attribute.
    private static final Set<String> QUOTE_UNIT_ATTRIBUTES = new Set<String>{
        'res_qprojectname', 'res_qproductname', 'res_qunit_type', 'res_qbedrooms', 'res_qplotarea',
        'res_qunit_virtual_iban', 'res_qvirtual_bank_account', 'res_qbankname', 'res_qbanknamear'
    };
    private static final Set<String> QUOTE_INSTALLMENT_ATTRIBUTES = new Set<String>{
        'res_qinstallment_num', 'res_qinstallment_percentage', 'res_qinstallment_amount',
        'res_qinstallment_due_date', 'res_qinstallment_type', 'res_qconstruction_progress'
    };
    // Account fields that only apply to Company accounts. Person-only fields are detected by name (__pc / Person*).
    private static final Set<String> COMPANY_ONLY_LEAVES = new Set<String>{
        'res_vat_registration_number__c', 'res_cr_number__c', 'res_company_organization__c', 'res_company_organization_arabic__c',
        'res_country_of_company_incorporation__c', 'res_country_of_company_incorporation_ar__c', 'res_document_company_type__c'
    };

    // The context objects cannot be created in tests, so tests inject definitions here.
    @TestVisible private static List<FieldDef> testDefs;

    public class MissingField {
        @AuraEnabled public String label;
        @AuraEnabled public String path;
        @AuraEnabled public String attribute;
        @AuraEnabled public String section;
        @AuraEnabled public String severity;
        @AuraEnabled public String reason;
        @AuraEnabled public String childObject;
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

    /** One context attribute resolved to a field path. childObject / childLookup are null for root-record fields. */
    @TestVisible
    private class FieldDef {
        @TestVisible String attribute;
        @TestVisible String section;
        @TestVisible String childObject;
        @TestVisible String childLookup;
        @TestVisible String severity = 'Error';
        @TestVisible List<String> tokens;
    }

    private class Rule {
        FieldDef def;
        String path;
        String leafLabel;
        String parentLabel;
        String parentApi;
        List<String> altTokens; // person copy of an Account field; either copy filled counts as present
        String filterField; // child rows are only checked where this checkbox is true
        Boolean links = true; // whether sample record links are offered
    }

    private class Walk {
        Object value;
        String brokenLookup;
    }

    @AuraEnabled(cacheable=false)
    public static CheckResult checkRecord(Id recordId) {
        CheckResult res = new CheckResult();
        if (recordId == null) {
            return res;
        }
        try {
            if ([SELECT RecordId, HasReadAccess FROM UserRecordAccess WHERE UserId = :UserInfo.getUserId() AND RecordId = :recordId LIMIT 1].HasReadAccess != true) {
                throw new AuraHandledException('You do not have access to this record.');
            }
            Schema.SObjectType rootType = recordId.getSobjectType();
            res.objectName = rootType.getDescribe().getName();

            List<FieldDef> defs = testDefs != null ? testDefs : loadDefinitions(rootType, res.configIssues);
            Boolean isPerson = isPersonAccount(rootType, recordId);

            // Group rules by evaluation target: the root record itself ('') or a child object + lookup.
            Set<String> seenPaths = new Set<String>();
            Map<String, List<Rule>> rulesByTarget = new Map<String, List<Rule>>();
            Map<String, Schema.SObjectType> targetTypes = new Map<String, Schema.SObjectType>();
            for (FieldDef d : defs) {
                Boolean isChild = String.isNotBlank(d.childObject);
                Schema.SObjectType targetType = isChild ? Schema.getGlobalDescribe().get(d.childObject) : rootType;
                if (targetType == null) {
                    res.configIssues.add(d.attribute + ': unknown object ' + d.childObject);
                    continue;
                }
                Rule r = buildRule(d, targetType, res.configIssues);
                if (r != null && isPerson == true) {
                    r = personCopy(r, targetType, res.configIssues);
                }
                if (r == null || !appliesToAccount(r, isPerson)) {
                    continue;
                }
                if (!classifyChildRule(r, targetType, res.configIssues)) {
                    continue;
                }
                String key = isChild ? d.childObject + '|' + d.childLookup : '';
                if (!seenPaths.add(key + '#' + r.path)) {
                    continue; // already checked through another attribute
                }
                if (!rulesByTarget.containsKey(key)) {
                    rulesByTarget.put(key, new List<Rule>());
                    targetTypes.put(key, targetType);
                }
                rulesByTarget.get(key).add(r);
            }

            for (String key : rulesByTarget.keySet()) {
                List<Rule> rules = rulesByTarget.get(key);
                Boolean isChild = key != '';
                String whereClause = isChild ? key.substringAfter('|') + ' = :recordId' : 'Id = :recordId';
                List<SObject> records = Database.queryWithBinds(
                    buildQuery(targetTypes.get(key), rules, whereClause), new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.SYSTEM_MODE);
                evaluate(rules, records, isChild, res);
                res.checkedCount += rules.size();
            }
            res.missing = errorsFirst(res.missing);
        } catch (Exception e) {
            throw new AuraHandledException('Unable to run the document field check: ' + e.getMessage());
        }
        return res;
    }

    // ------------------------------------------------------------------ context definition

    private static List<FieldDef> loadDefinitions(Schema.SObjectType rootType, List<String> issues) {
        List<FieldDef> defs = new List<FieldDef>();
        String rootName = rootType.getDescribe().getName();

        List<ContextDefinitionVersion> versions = [
            SELECT Id FROM ContextDefinitionVersion
            WHERE ContextDefinition.DeveloperName = :CONTEXT_DEFINITION AND IsActive = true
            WITH SYSTEM_MODE
            ORDER BY VersionNumber DESC LIMIT 1
        ];
        if (versions.isEmpty()) {
            issues.add('No active version of context definition ' + CONTEXT_DEFINITION + ' was found.');
            return defs;
        }

        List<ContextNodeMapping> nodeMappings = [
            SELECT Id, Object, ContextMappingId, ContextNode.Title
            FROM ContextNodeMapping
            WHERE ContextMapping.ContextDefinitionVersionId = :versions[0].Id
            WITH SYSTEM_MODE
        ];
        Map<Id, ContextNodeMapping> nodeById = new Map<Id, ContextNodeMapping>(nodeMappings);

        List<ContextAttributeMapping> attrMappings = [
            SELECT Id, ContextNodeMappingId, ContextAttribute.Title, ContextAttribute.Description
            FROM ContextAttributeMapping
            WHERE ContextNodeMappingId IN :nodeById.keySet()
            WITH SYSTEM_MODE
        ];
        Map<Id, List<ContextAttrHydrationDetail>> detailsByAttr = new Map<Id, List<ContextAttrHydrationDetail>>();
        for (ContextAttrHydrationDetail h : [
            SELECT Id, ContextAttributeMappingId, ObjectName, QueryAttribute, ParentHydrationDetailId
            FROM ContextAttrHydrationDetail
            WHERE ContextAttributeMappingId IN :attrMappings
            WITH SYSTEM_MODE
        ]) {
            if (!detailsByAttr.containsKey(h.ContextAttributeMappingId)) {
                detailsByAttr.put(h.ContextAttributeMappingId, new List<ContextAttrHydrationDetail>());
            }
            detailsByAttr.get(h.ContextAttributeMappingId).add(h);
        }

        // The mapping (e.g. ContractNodeMapping / QuoteNodeMapping) with the most fields hydrated onto this object wins.
        Map<Id, Integer> fieldsPerMapping = new Map<Id, Integer>();
        for (ContextAttributeMapping am : attrMappings) {
            ContextNodeMapping nm = nodeById.get(am.ContextNodeMappingId);
            if (nm.Object == rootName && am.ContextAttribute.Title != PARENT_REFERENCE && detailsByAttr.containsKey(am.Id)) {
                Integer n = fieldsPerMapping.get(nm.ContextMappingId);
                fieldsPerMapping.put(nm.ContextMappingId, (n == null ? 0 : n) + 1);
            }
        }
        Id chosen;
        Integer best = 0;
        for (Id mappingId : fieldsPerMapping.keySet()) {
            if (fieldsPerMapping.get(mappingId) > best) {
                best = fieldsPerMapping.get(mappingId);
                chosen = mappingId;
            }
        }
        if (chosen == null) {
            return defs; // nothing in the definition is hydrated from this object
        }

        // Child nodes: ParentReference hydrates "<child>.<lookup>"; keep nodes whose lookup points at the root object.
        Map<Id, String> childLookupByNode = new Map<Id, String>();
        for (ContextAttributeMapping am : attrMappings) {
            ContextNodeMapping nm = nodeById.get(am.ContextNodeMappingId);
            if (nm.ContextMappingId != chosen || nm.Object == rootName || am.ContextAttribute.Title != PARENT_REFERENCE) {
                continue;
            }
            List<String> tokens = chain(detailsByAttr.get(am.Id));
            Schema.SObjectType childType = Schema.getGlobalDescribe().get(nm.Object);
            if (tokens.size() == 1 && childType != null) {
                String lookup = resolveLookup(childType, tokens[0], rootType);
                if (lookup != null) {
                    childLookupByNode.put(nm.Id, lookup);
                }
            }
        }

        Set<String> seen = new Set<String>();
        for (ContextAttributeMapping am : attrMappings) {
            ContextNodeMapping nm = nodeById.get(am.ContextNodeMappingId);
            if (nm.ContextMappingId != chosen || am.ContextAttribute.Title == PARENT_REFERENCE || !detailsByAttr.containsKey(am.Id)) {
                continue;
            }
            Boolean isRoot = nm.Object == rootName;
            if (!isRoot && !childLookupByNode.containsKey(nm.Id)) {
                continue;
            }
            String description = am.ContextAttribute.Description == null ? '' : am.ContextAttribute.Description.toLowerCase();
            if (description.contains(TAG_SKIP)) {
                continue;
            }
            FieldDef d = new FieldDef();
            d.attribute = am.ContextAttribute.Title;
            d.section = isRoot ? 'Header' : nm.ContextNode.Title;
            d.childObject = isRoot ? null : nm.Object;
            d.childLookup = isRoot ? null : childLookupByNode.get(nm.Id);
            d.severity = description.contains(TAG_OPTIONAL) ? 'Warning' : 'Error';
            d.tokens = chain(detailsByAttr.get(am.Id));
            if (!d.tokens.isEmpty() && (description.contains(TAG_INFO) || INFO_LEAVES.contains(d.tokens[d.tokens.size() - 1].toLowerCase()))) {
                d.severity = 'Info';
            }
            if (d.tokens.isEmpty() || !seen.add(d.section + '|' + String.join(d.tokens, '.'))) {
                continue;
            }
            defs.add(d);
        }
        return defs;
    }

    /** Orders hydration details root-first (Contract -> CustomerSigned -> MailingCountry) and returns the query attributes. */
    private static List<String> chain(List<ContextAttrHydrationDetail> details) {
        List<String> tokens = new List<String>();
        if (details == null) {
            return tokens;
        }
        Map<Id, ContextAttrHydrationDetail> byParent = new Map<Id, ContextAttrHydrationDetail>();
        ContextAttrHydrationDetail current;
        for (ContextAttrHydrationDetail h : details) {
            if (h.ParentHydrationDetailId == null) {
                current = h;
            } else {
                byParent.put(h.ParentHydrationDetailId, h);
            }
        }
        Integer guard = 0;
        while (current != null && guard++ < 10) {
            tokens.add(current.QueryAttribute);
            current = byParent.get(current.Id);
        }
        return tokens;
    }

    // ------------------------------------------------------------------ rule resolution

    private static Rule buildRule(FieldDef d, Schema.SObjectType type, List<String> issues) {
        Rule r = new Rule();
        r.def = d;
        r.path = String.join(d.tokens, '.');
        String err = validatePath(type, d.tokens, r);
        if (err != null) {
            issues.add(d.attribute + ': ' + err);
            return null;
        }
        return r;
    }

    /** Returns an error string, or null when the path is valid and readable by the running user. */
    private static String validatePath(Schema.SObjectType start, List<String> tokens, Rule capture) {
        Schema.SObjectType current = start;
        String previousLabel = null;
        for (Integer i = 0; i < tokens.size(); i++) {
            Schema.DescribeSObjectResult d = current.getDescribe();
            String token = tokens[i];
            if (i == tokens.size() - 1) {
                Schema.SObjectField f = d.fields.getMap().get(token);
                if (f == null) {
                    return 'field ' + token + ' not found on ' + d.getName();
                }
                Schema.DescribeFieldResult fd = f.getDescribe();
                capture.leafLabel = cleanLabel(fd.getLabel());
                capture.parentLabel = d.getLabel();
                if (d.getName() == 'UserRole' && previousLabel != null) {
                    // A user's role is reported on the User, not as a separate Role section
                    capture.parentLabel = previousLabel;
                    capture.leafLabel = 'Role ' + capture.leafLabel;
                }
                capture.parentApi = d.getName();
            } else {
                Schema.SObjectType next = null;
                for (Schema.SObjectField f : d.fields.getMap().values()) {
                    Schema.DescribeFieldResult fd = f.getDescribe();
                    if (fd.getType() == Schema.DisplayType.REFERENCE && fd.getRelationshipName() != null
                        && fd.getRelationshipName().equalsIgnoreCase(token) && !fd.getReferenceTo().isEmpty()) {
                        next = fd.getReferenceTo()[0];
                        break;
                    }
                }
                if (next == null) {
                    return 'relationship ' + token + ' not found on ' + d.getName();
                }
                previousLabel = d.getLabel();
                current = next;
            }
        }
        return null;
    }

    /** Returns the API name of a lookup on child that points at parent, or null. */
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

    // ------------------------------------------------------------------ applicability

    /** True / false for the record's Account (Person vs Company); null when the record has no Account or Person Accounts are off. */
    private static Boolean isPersonAccount(Schema.SObjectType rootType, Id recordId) {
        Map<String, Schema.SObjectField> rootFields = rootType.getDescribe().fields.getMap();
        Map<String, Schema.SObjectField> accFields = Schema.Account.SObjectType.getDescribe().fields.getMap();
        if (!rootFields.containsKey('accountid') || !accFields.containsKey('ispersonaccount')) {
            return null;
        }
        List<SObject> rows = Database.queryWithBinds('SELECT Account.IsPersonAccount FROM ' + rootType.getDescribe().getName() + ' WHERE Id = :recordId',
            new Map<String, Object>{ 'recordId' => recordId }, AccessLevel.SYSTEM_MODE);
        if (rows.isEmpty() || rows[0].getSObject('Account') == null) {
            return null;
        }
        return (Boolean) rows[0].getSObject('Account').get('IsPersonAccount');
    }

    /** Person accounts: no Contact fields and no company-only fields. Company accounts: no person-only fields. */
    private static Boolean appliesToAccount(Rule r, Boolean isPerson) {
        if (isPerson == null) {
            return true;
        }
        String leaf = r.def.tokens[r.def.tokens.size() - 1].toLowerCase();
        Boolean personOnly = leaf.endsWith('__pc') || leaf.startsWith('person') || leaf.contains('person');
        Boolean companyOnly = COMPANY_ONLY_LEAVES.contains(leaf) || r.parentApi == 'Contact';
        return isPerson ? !companyOnly : !personOnly;
    }

    /** For a person account, an Account field with a person twin (X__c / X__pc) counts as present when either copy is filled. */
    private static Rule personCopy(Rule r, Schema.SObjectType type, List<String> issues) {
        String leaf = r.def.tokens[r.def.tokens.size() - 1];
        if (r.parentApi != 'Account' || !leaf.endsWith('__c')
            || !Schema.Account.SObjectType.getDescribe().fields.getMap().containsKey((leaf.removeEnd('__c') + '__pc').toLowerCase())) {
            return r;
        }
        List<String> alt = new List<String>(r.def.tokens);
        alt[alt.size() - 1] = leaf.removeEnd('__c') + '__pc';
        if (validatePath(type, alt, new Rule()) == null) {
            r.altTokens = alt;
        }
        return r;
    }

    /** Sets which child rows a rule is checked on, and whether links to them are offered. */
    private static Boolean classifyChildRule(Rule r, Schema.SObjectType targetType, List<String> issues) {
        if (String.isBlank(r.def.childObject)) {
            return true;
        }
        String leaf = r.def.tokens[r.def.tokens.size() - 1].toLowerCase();
        Boolean viaProduct = r.def.tokens.size() > 1 && PRODUCT_PARENTS.contains(r.def.tokens[0].toLowerCase());
        String flag = null;
        String attr = r.def.attribute == null ? '' : r.def.attribute.toLowerCase();
        if (QUOTE_INSTALLMENT_ATTRIBUTES.contains(attr)) {
            flag = FLAG_INSTALLMENT;
            r.links = !viaProduct;
        } else if (QUOTE_UNIT_ATTRIBUTES.contains(attr)) {
            flag = FLAG_UNIT;
        } else if (INSTALLMENT_LEAVES.contains(leaf)) {
            flag = FLAG_INSTALLMENT;
            r.links = !viaProduct;
        } else if (PRICE_WORDS_LEAVES.contains(leaf)) {
            flag = FLAG_UNIT; // checked on Unit rows only, so links point only to Unit rows
        } else if (viaProduct) {
            flag = FLAG_UNIT; // product and inventory data only matters on the Unit row
        }
        if (flag != null) {
            if (targetType.getDescribe().fields.getMap().containsKey(flag.toLowerCase())) {
                r.filterField = flag;
            }
        }
        return true;
    }

    /** Drops "Document" / "Doc" from the front of a label, except image fields (e.g. Document Image Name). */
    private static String cleanLabel(String label) {
        if (label == null || label.containsIgnoreCase('image')) {
            return label;
        }
        String cleaned = label.replaceFirst('(?i)^(document|doc)\\s+', '').trim();
        return String.isBlank(cleaned) ? label : cleaned;
    }

    // ------------------------------------------------------------------ query + evaluation

    private static String buildQuery(Schema.SObjectType type, List<Rule> rules, String whereClause) {
        Set<String> paths = new Set<String>{ 'Id' };
        for (Rule r : rules) {
            paths.add(r.path);
            if (r.altTokens != null) {
                paths.add(String.join(r.altTokens, '.'));
            }
            if (r.filterField != null) {
                paths.add(r.filterField);
            }
        }
        return 'SELECT ' + String.join(new List<String>(paths), ', ') + ' FROM ' + type.getDescribe().getName()
            + ' WHERE ' + whereClause + ' LIMIT ' + CHILD_LIMIT;
    }

    private static void evaluate(List<Rule> rules, List<SObject> records, Boolean isChild, CheckResult res) {
        for (Rule r : rules) {
            MissingField mf = null;
            List<SObject> scope = records;
            if (r.filterField != null) {
                scope = new List<SObject>();
                for (SObject rec : records) {
                    if (rec.get(r.filterField) == true) {
                        scope.add(rec);
                    }
                }
            }
            for (SObject rec : scope) {
                Walk w = walk(rec, r.def.tokens);
                if (!isBlank(w.value)) {
                    continue;
                }
                if (r.altTokens != null && !isBlank(walk(rec, r.altTokens).value)) {
                    continue;
                }
                if (mf == null) {
                    mf = new MissingField();
                    mf.label = r.leafLabel;
                    mf.path = r.path;
                    mf.attribute = r.def.attribute;
                    mf.section = r.parentLabel; // group by the object that holds the field, e.g. Account, Contact, Quote
                    mf.severity = r.def.severity;
                    mf.childObject = r.def.childObject;
                    mf.totalCount = scope.size();
                    mf.missingCount = 0;
                    mf.reason = w.brokenLookup != null ? w.brokenLookup + ' is empty' : null;
                }
                mf.missingCount++;
                if (r.links && mf.sampleRecordIds.size() < SAMPLE_SIZE) {
                    mf.sampleRecordIds.add(rec.Id);
                }
            }
            if (mf != null) {
                res.missing.add(mf);
            }
        }
    }

    private static Walk walk(SObject rec, List<String> tokens) {
        Walk w = new Walk();
        SObject current = rec;
        for (Integer i = 0; i < tokens.size() - 1; i++) {
            current = current.getSObject(tokens[i]);
            if (current == null) {
                w.brokenLookup = tokens[i];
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

    /** Errors first, otherwise keeps definition order. */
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