public with sharing class QualRosterController {

    private static final String FAQP_ACCOUNT_RT  = 'FAQP_Account';

    @AuraEnabled(cacheable=true)
    public static SearchResultWrapper searchRecruitClassAndContacts(String searchKey) {
        SearchResultWrapper result = new SearchResultWrapper();
        if (String.isBlank(searchKey) || searchKey.trim().length() < 1) return result;

        String keyword = '%' + searchKey.trim() + '%';

        result.recruitClasses = [
            SELECT Id, Name
            FROM   Account
            WHERE  Name LIKE :keyword
            AND    RecordType.DeveloperName = :FAQP_ACCOUNT_RT
            AND    IsPersonAccount = false
            ORDER BY Name ASC
            LIMIT  10
        ];

        List<Account> rawEmployees = [
            SELECT Id, Name, LastName, FirstName, TINS_NUMBER__c, PersonContactId
            FROM   Account
            WHERE  IsPersonAccount = true
            AND    (Name LIKE :keyword )
            ORDER BY LastName ASC, FirstName ASC
            LIMIT  20
        ];

        Map<String, Account> uniqueByName = new Map<String, Account>();
        for (Account a : rawEmployees) {
            String key = a.Name.toLowerCase().trim();
            if (!uniqueByName.containsKey(key)) uniqueByName.put(key, a);
        }

        for (Account a : uniqueByName.values()) {
            ContactSearchItem item  = new ContactSearchItem();
            item.Id              = a.Id;
            item.Name            = formatName(a.LastName, a.FirstName);
            item.TINS            = a.TINS_NUMBER__c;
            item.PersonContactId = a.PersonContactId;
            result.contacts.add(item);
        }
        return result;
    }
    @TestVisible
    private static String rosterUserGroup = System.Label.FAQP_Qual_Roster_User_Group;

    @AuraEnabled(cacheable=true)
    public static List<UserResult> searchUsers(String searchKey) {
        List<UserResult> results = new List<UserResult>();
        if (String.isBlank(searchKey) || searchKey.trim().length() < 1) {
            return results;
        }

        Set<Id> allowedUserIds = getPublicGroupUserIds(rosterUserGroup);
        if (allowedUserIds.isEmpty()) {
            return results;
        }

        String keyword = '%' + searchKey.trim() + '%';
        for (User u : [
            SELECT Id, Name, Title
            FROM   User
            WHERE  Id IN :allowedUserIds
            AND    Name LIKE :keyword
            AND    IsActive = true
            ORDER BY Name ASC
            LIMIT 10
        ]) {
            UserResult ur = new UserResult();
            ur.Id    = u.Id;
            ur.Name  = u.Name;
            ur.Title = u.Title;
            results.add(ur);
        }
        return results;
    }

    @TestVisible
    private static Set<Id> getPublicGroupUserIds(String groupDeveloperName) {
        Set<Id> userIds = new Set<Id>();
        if (String.isBlank(groupDeveloperName)) return userIds;

        Set<Id> groupIds = new Map<Id, Group>([
            SELECT Id FROM Group
            WHERE  DeveloperName = :groupDeveloperName
            AND    Type = 'Regular'
            LIMIT  1
        ]).keySet();

        Set<Id> visited = new Set<Id>();
        String userPrefix = User.SObjectType.getDescribe().getKeyPrefix();

        while (!groupIds.isEmpty()) {
            visited.addAll(groupIds);
            Set<Id> nextGroupIds = new Set<Id>();
            for (GroupMember gm : [
                SELECT UserOrGroupId
                FROM   GroupMember
                WHERE  GroupId IN :groupIds
            ]) {
                Id memberId = gm.UserOrGroupId;
                if (String.valueOf(memberId).startsWith(userPrefix)) {
                    userIds.add(memberId);
                } else if (!visited.contains(memberId)) {
                    nextGroupIds.add(memberId);
                }
            }
            groupIds = nextGroupIds;
        }
        return userIds;
    }

    @AuraEnabled(cacheable=false)
    public static List<MemberRow> getContactMembers(Id recruitClassId, Id contactId) {
        List<MemberRow> rows = new List<MemberRow>();

        if (recruitClassId != null) {
            for (AccountContactRelation acr : [
                SELECT  Id,
                        ContactId,
                        Contact.Name,
                        Contact.LastName,
                        Contact.FirstName,
                        Contact.Account.Id,
                        Contact.FAQP_Division__c,
                        Contact.FAQP_Region__c,
                        Contact.Account.TINS_NUMBER__c,
                        Contact.Is_Firearms_Instructor__c
                FROM    AccountContactRelation
                WHERE   AccountId = :recruitClassId
                AND     IsActive  = true
                ORDER BY Contact.LastName ASC, Contact.FirstName ASC
                LIMIT   500
            ]) {
                MemberRow row       = new MemberRow();
                row.memberId        = acr.Id;
                row.contactId       = acr.ContactId;
                row.personAccountId = acr.Contact?.Account?.Id;
                // Format as "LastName FirstName"
                String lastName  = acr.Contact?.LastName;
                String firstName = acr.Contact?.FirstName;
                row.contactName  = formatName(lastName, firstName);
                row.tins            = acr.Contact.Account?.TINS_NUMBER__c;
                row.division        = acr.Contact?.FAQP_Division__c;
                row.region          = acr.Contact?.FAQP_Region__c != null
                                      ? String.valueOf(acr.Contact.FAQP_Region__c) : null;
                row.isFirearmsInstructor = acr.Contact?.Is_Firearms_Instructor__c == true;
                row.recruitClassId  = recruitClassId;
                rows.add(row);
            }
            return rows;
        }

        if (contactId != null) {
            List<Account> employees = [
                SELECT Id, Name, LastName, FirstName, TINS_NUMBER__c, PersonContactId,
                       FAQP_Region__pc, FAQP_Division__pc, Is_Firearms_Instructor__pc
                FROM   Account
                WHERE  Id = :contactId
                AND    IsPersonAccount = true
                LIMIT  1
            ];

            if (!employees.isEmpty()) {
                Account emp = employees[0];
                if (emp.PersonContactId != null) {
                    MemberRow row       = new MemberRow();
                    row.memberId        = null;
                    row.contactId       = emp.PersonContactId;
                    row.personAccountId = emp.Id;
                    row.contactName     = formatName(emp.LastName, emp.FirstName);
                    row.tins            = emp.TINS_NUMBER__c;
                    row.division        = emp.FAQP_Division__pc;
                    row.region          = String.valueOf(emp.FAQP_Region__pc);
                    row.isFirearmsInstructor = emp.Is_Firearms_Instructor__pc == true;
                    row.recruitClassId  = null;
                    rows.add(row);
                }
            }
            return rows;
        }

        return rows;
    }

    @AuraEnabled(cacheable=false)
    public static Boolean checkRosterLabelExists(String rosterLabel) {
        if (String.isBlank(rosterLabel)) return false;
        String lowerLabel = rosterLabel.trim().toLowerCase();
        List<FIR_Qualification_Form__c> existing = [
            SELECT Id, Qual_Roster_Label__c
            FROM   FIR_Qualification_Form__c
            WHERE  Qual_Roster_Label__c != null
            LIMIT  2000
        ];
        for (FIR_Qualification_Form__c f : existing) {
            if (f.Qual_Roster_Label__c != null &&
                f.Qual_Roster_Label__c.trim().toLowerCase() == lowerLabel) {
                return true;
            }
        }
        return false;
    }

    // ═══════════════════════════════════════════════════════════════════════
    // addToRoster — creates ONE FIR Qualification Form per contact,
    // then creates multiple FIR Weapon Qualification Detail records
    // from the weaponEntries array on each payload item.
    // ═══════════════════════════════════════════════════════════════════════
    @AuraEnabled
    public static Integer addToRoster(
        String rosterPayload,
        Id     recruitClassId,
        Date   testDate,
        Id     instructorId,
        String location,
        String rosterLabel
    ) {
        List<MemberPayload> payloadList =
            (List<MemberPayload>) JSON.deserialize(rosterPayload, List<MemberPayload>.class);

        if (payloadList == null || payloadList.isEmpty()) return 0;

        // Collect all contact Ids to resolve display names
        List<Id> allContactIds = new List<Id>();
        for (MemberPayload mp : payloadList) {
            if (String.isNotBlank(mp.contactId)) allContactIds.add(mp.contactId);
        }

        Map<Id, Contact> contactMap = allContactIds.isEmpty()
            ? new Map<Id, Contact>()
            : new Map<Id, Contact>([
                SELECT Id, Name FROM Contact WHERE Id IN :allContactIds
              ]);

        // Build one FIR Qualification Form per contact (per payload item)
        List<MemberPayload>             aligned  = new List<MemberPayload>();
        List<FIR_Qualification_Form__c> firForms = new List<FIR_Qualification_Form__c>();

        for (MemberPayload mp : payloadList) {
            if (String.isBlank(mp.contactId)) continue;

            Contact c           = contactMap.get(mp.contactId);
            String  displayName = (c != null ? c.Name : mp.contactName);
            if (String.isBlank(displayName)) continue;

            aligned.add(mp);

            FIR_Qualification_Form__c fir = new FIR_Qualification_Form__c(
                Name                 = displayName + ' - FIR',
                Test_Date__c         = testDate,
                Location__c          = location,
                Light_Condition__c   = mp.lightningCondition,
                ContactName__c       = mp.contactId,
                Recruit_Class_FTU_Group__c     = recruitClassId,
                Status__c            = 'Pending grading',
                Qual_Roster_Label__c = String.isNotBlank(rosterLabel) ? rosterLabel.trim() : null
            );
            if (instructorId != null) fir.Firearms_Instrutor__c = instructorId;
            firForms.add(fir);
        }
        insert firForms;

        // ---- Qualification-attempt calculation ----------------------------
        // Only Qualified = 'No' records count. For each contact+weapon, take the
        // highest 'No' attempt IN THIS PERIOD (Jan-Jun or Jul-Dec) and add 1.
        // Qualified = 'Yes' (and ungraded) records are ignored, so the next
        // attempt = highest failed attempt + 1, or 1st if there are none.
        Set<Id> contactIdSet = new Set<Id>();
        for (MemberPayload mp : aligned) contactIdSet.add((Id) mp.contactId);
        Map<String, Integer> failedMax = maxFailedAttemptThisPeriod(contactIdSet, testDate);
        Date attemptDate = (testDate != null ? testDate : Date.today());

        // Build FIR Weapon Qualification Detail records from weaponEntries
        List<FIR_Weapon_Qualification_Detail__c> weapons =
            new List<FIR_Weapon_Qualification_Detail__c>();

        for (Integer i = 0; i < aligned.size(); i++) {
            Id            firId = firForms[i].Id;
            MemberPayload mp    = aligned[i];

            if (mp.weaponEntries != null) {
                for (WeaponEntry we : mp.weaponEntries) {
                    FIR_Weapon_Qualification_Detail__c det = new FIR_Weapon_Qualification_Detail__c(
                        FIR_Qualification_Form__c = firId
                    );
                    if (String.isNotBlank(we.weaponType))   det.Weapon_Type__c   = we.weaponType;
                    if (String.isNotBlank(we.manufacturer)) det.Manufacturer__c  = we.manufacturer;
                    if (String.isNotBlank(we.model))        det.Model__c         = we.model;
                    if (String.isNotBlank(we.sightType))    det.Sight_Type__c    = we.sightType;

                    
                    if (String.isNotBlank(we.weaponType)) {
                        String pkey = weaponKey(mp.contactId, we.weaponType,
                                                we.manufacturer, we.model, we.sightType);
                        Integer nextInt = failedMax.containsKey(pkey)
                                          ? failedMax.get(pkey) + 1
                                          : 1;
                        if (nextInt > QualRosterGradingController.MAX_ATTEMPTS) {
                            String nm = contactMap.containsKey(mp.contactId)
                                        ? contactMap.get(mp.contactId).Name : 'this employee';
                            throw new AuraHandledException(
                                'Maximum attempts reached for ' + nm + ' on ' + we.weaponType + ' this period.');
                        }
                        det.Qualification_Attempt__c = QualRosterGradingController.intToAttempt(nextInt);
                        det.Attempt_Date__c          = attemptDate;
                        // advance in-memory so multiple new rows increment correctly
                        failedMax.put(pkey, nextInt);
                    }
                    weapons.add(det);
                }
            }
        }
        if (!weapons.isEmpty()) insert weapons;

        return aligned.size();
    }

    /**
     * Highest FAILED (Qualified = 'No') attempt for each contact+weapon within
     * the same period as refDate. Qualified = 'Yes' and ungraded records are
     * excluded. Keyed by weaponKey (contact + type + manufacturer + model +
     * sight) -> max failed attempt int.
     */
    private static Map<String, Integer> maxFailedAttemptThisPeriod(Set<Id> contactIds, Date refDate) {
        Map<String, Integer> out = new Map<String, Integer>();
        if (contactIds == null || contactIds.isEmpty()) return out;
        Date pStart = QualRosterGradingController.periodStart(refDate);
        Date pEnd   = QualRosterGradingController.periodEnd(refDate);

        for (FIR_Weapon_Qualification_Detail__c d : [
            SELECT Weapon_Type__c, Manufacturer__c, Model__c, Sight_Type__c,
                   Qualification_Attempt__c, Attempt_Date__c,
                   FIR_Qualification_Form__r.ContactName__c,
                   FIR_Qualification_Form__r.Test_Date__c
            FROM   FIR_Weapon_Qualification_Detail__c
            WHERE  FIR_Qualification_Form__r.ContactName__c IN :contactIds
            AND    Weapon_Type__c != null
            AND    Qualified__c = 'No'
        ]) {
            Date eff = d.Attempt_Date__c != null
                       ? d.Attempt_Date__c
                       : d.FIR_Qualification_Form__r.Test_Date__c;
            if (eff == null || eff < pStart || eff > pEnd) continue;

            String key = weaponKey(d.FIR_Qualification_Form__r.ContactName__c, d.Weapon_Type__c,
                                   d.Manufacturer__c, d.Model__c, d.Sight_Type__c);
            Integer a  = QualRosterGradingController.attemptToInt(d.Qualification_Attempt__c);
            if (!out.containsKey(key) || a > out.get(key)) {
                out.put(key, a);
            }
        }
        return out;
    }

    /**
     * Identity of one weapon for attempt counting:
     * contact | type | manufacturer | model | sight (trimmed, case-insensitive).
     * Blank parts are kept as '' so they still compare consistently.
     */
    @TestVisible
    private static String weaponKey(String contactId, String weaponType,
                                    String manufacturer, String model, String sightType) {
        return String.join(new List<String>{
            norm(contactId), norm(weaponType), norm(manufacturer), norm(model), norm(sightType)
        }, '|');
    }

    private static String norm(String v) {
        return String.isBlank(v) ? '' : v.trim().toLowerCase();
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Helper: format name as "LastName FirstName"
    // ═══════════════════════════════════════════════════════════════════════
    private static String formatName(String lastName, String firstName) {
        String ln = String.isNotBlank(lastName)  ? lastName.trim()  : '';
        String fn = String.isNotBlank(firstName) ? firstName.trim() : '';
        if (String.isNotBlank(ln) && String.isNotBlank(fn)) {
            return ln + ' ' + fn;
        }
        return String.isNotBlank(ln) ? ln : fn;
    }

    // ═══════════════════════════════════════════════════════════════════════
    // Inner classes
    // ═══════════════════════════════════════════════════════════════════════

    public class MemberRow {
        @AuraEnabled public String  memberId;
        @AuraEnabled public String  contactId;
        @AuraEnabled public String  personAccountId;
        @AuraEnabled public String  contactName;
        @AuraEnabled public Decimal  tins;
        @AuraEnabled public String  division;
        @AuraEnabled public String  region;
        @AuraEnabled public Boolean isFirearmsInstructor;
        @AuraEnabled public String  recruitClassId;
    }

    public class WeaponEntry {
        public String weaponType;
        public String manufacturer;
        public String model;
        public String sightType;
    }

    public class MemberPayload {
        public String memberId;
        public String contactId;
        public String contactName;
        public String lightningCondition;
        public List<WeaponEntry> weaponEntries;
    }

    public class SearchResultWrapper {
        @AuraEnabled public List<Account>           recruitClasses = new List<Account>();
        @AuraEnabled public List<ContactSearchItem> contacts       = new List<ContactSearchItem>();
    }

    public class ContactSearchItem {
        @AuraEnabled public Id     Id;
        @AuraEnabled public String Name;
        @AuraEnabled public Decimal TINS;
        @AuraEnabled public Id     PersonContactId;
    }

    public class UserResult {
        @AuraEnabled public Id     Id;
        @AuraEnabled public String Name;
        @AuraEnabled public String Title;
    }
}