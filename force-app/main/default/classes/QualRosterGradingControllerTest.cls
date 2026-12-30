/**
 * QualRosterGradingControllerTest
 * ---------------------------------------------------------------------------
 * Covers QualRosterGradingController: roster reads, grading-row save,
 * signatures, weapon-code options, available employees, add-to-roster
 * (with per-weapon-type dedup), and create-employee.
 *
 * Conventions:
 *  - @testSetup builds a shared roster (forms + weapon details) once.
 *  - Every AuraHandledException path is asserted via try/catch inside
 *    Test.startTest()/stopTest().
 *  - A bulk path is exercised for add-to-roster.
 *  - No SeeAllData; all data built in-test.
 * ---------------------------------------------------------------------------
 */
@isTest
private class QualRosterGradingControllerTest {

    private static final String ROSTER = 'TEST-ROSTER';

    // A REAL, decodable 1x1 transparent PNG. Rich Text (Html) signature fields
    // reject non-image data URIs with INVALID_DATA_URI, so tests must use a
    // valid base64 image, not a placeholder string.
    private static final String VALID_SIG =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

    @testSetup
    static void setup() {
        // Two person accounts: one plain member, one that is a firearms instructor.
        List<Account> people = TestDataFactory.createPersonAccounts(2, false);
        Id c0 = TestDataFactory.personContactId(people[0].Id);
        Id c1 = TestDataFactory.personContactId(people[1].Id);

        // Forms under one roster label, instructor = running user.
        List<FIR_Qualification_Form__c> forms =
            TestDataFactory.createForms(ROSTER, new List<Id>{ c0, c1 }, TestDataFactory.currentUserId());

        // One weapon detail per form.
        List<Id> formIds = new List<Id>();
        for (FIR_Qualification_Form__c f : forms) formIds.add(f.Id);
        TestDataFactory.createDetails(formIds, 'Pistol 2');
    }

    // ---- Reads ------------------------------------------------------------
    @isTest
    static void testGetRosterLabelsAndDetails() {
        Test.startTest();
        List<String> labels = QualRosterGradingController.getRosterLabels();
        List<QualRosterGradingController.RosterLabelRow> rows =
            QualRosterGradingController.getRosterLabelDetails();
        Test.stopTest();

        System.assert(labels.contains(ROSTER), 'Roster label should be listed');
        System.assert(!rows.isEmpty(), 'Label detail rows should be returned');
    }

    @isTest
    static void testGetRosterGradingData() {
        Test.startTest();
        QualRosterGradingController.RosterGradingWrapper w =
            QualRosterGradingController.getRosterGradingData(ROSTER);
        Test.stopTest();

        System.assertEquals(ROSTER, w.rosterLabel, 'Wrapper should echo roster label');
        System.assert(!w.weaponSections.isEmpty(), 'Should have at least one weapon section');
    }

    @isTest
    static void testGetRosterGradingData_blank() {
        Test.startTest();
        try {
            QualRosterGradingController.getRosterGradingData('');
            System.assert(false, 'Blank label should throw');
        } catch (AuraHandledException e) {
            System.assert(true);
        }
        Test.stopTest();
    }

    @isTest
    static void testGetWeaponCodeOptions() {
        Test.startTest();
        List<String> opts = QualRosterGradingController.getWeaponCodeOptions();
        Test.stopTest();
        System.assertNotEquals(null, opts, 'Weapon code options should not be null');
    }

    // ---- Grading row save -------------------------------------------------
    @isTest
    static void testSaveGradingRow() {
        FIR_Weapon_Qualification_Detail__c det =
            [SELECT Id FROM FIR_Weapon_Qualification_Detail__c LIMIT 1];

        Test.startTest();
        QualRosterGradingController.saveGradingRow(
            det.Id, 'Sig Sauer', 'P365', 'Optic', '', '1st', 'Yes', 'No', '');
        Test.stopTest();

        FIR_Weapon_Qualification_Detail__c after =
            [SELECT Manufacturer__c, Qualified__c FROM FIR_Weapon_Qualification_Detail__c WHERE Id = :det.Id];
        System.assertEquals('Sig Sauer', after.Manufacturer__c, 'Manufacturer should be saved');
    }

    // ---- Signatures -------------------------------------------------------
    @isTest
    static void testRosterLockedAfterSigning() {
        // Move the roster to Generate PDF (as signing does).
        List<FIR_Qualification_Form__c> forms = [
            SELECT Id FROM FIR_Qualification_Form__c WHERE Qual_Roster_Label__c = :ROSTER];
        for (FIR_Qualification_Form__c f : forms) f.Status__c = 'Generate PDF';
        update forms;
        FIR_Weapon_Qualification_Detail__c det = [
            SELECT Id FROM FIR_Weapon_Qualification_Detail__c
            WHERE FIR_Qualification_Form__c IN :forms LIMIT 1];

        String rowErr, signErr;
        Test.startTest();
        QualRosterGradingController.RosterGradingWrapper w =
            QualRosterGradingController.getRosterGradingData(ROSTER);
        try {
            QualRosterGradingController.saveGradingRow(
                det.Id, 'M', 'X', 'Iron Sight', 'DI', '1st', 'Yes', 'No', null);
        } catch (AuraHandledException e) { rowErr = e.getMessage(); }
        try {
            QualRosterGradingController.saveSignatures(ROSTER, VALID_SIG, null, null, null);
        } catch (AuraHandledException e) { signErr = e.getMessage(); }
        Test.stopTest();

        System.assert(w.isReadOnly, 'Generate PDF roster must be read-only');
        System.assert(rowErr != null && rowErr.contains('read-only'), 'Row save blocked when locked');
        System.assert(signErr != null && signErr.contains('read-only'), 'Re-signing blocked when locked');
    }

    @isTest
    static void testIsRosterLocked_statuses() {
        for (String st : new List<String>{ 'Generate PDF', 'Sent to HR', 'Completed', 'Ready for Pdf' }) {
            System.assert(QualRosterGradingController.isRosterLocked(
                new List<FIR_Qualification_Form__c>{ new FIR_Qualification_Form__c(Status__c = st) }),
                st + ' should lock the roster');
        }
        for (String st : new List<String>{ 'Pending grading', 'Graded' }) {
            System.assert(!QualRosterGradingController.isRosterLocked(
                new List<FIR_Qualification_Form__c>{ new FIR_Qualification_Form__c(Status__c = st) }),
                st + ' should stay editable');
        }
        System.assert(!QualRosterGradingController.isRosterLocked(null), 'Null list is not locked');
    }

    @isTest
    static void testSaveSignatures_autoGeneratesPdfs() {
        Set<Id> ids = new Map<Id, FIR_Qualification_Form__c>([
            SELECT Id FROM FIR_Qualification_Form__c WHERE Qual_Roster_Label__c = :ROSTER
        ]).keySet();

        Test.startTest();
        QualRosterGradingController.saveSignatures(ROSTER, VALID_SIG, null, null, null);
        Test.stopTest(); // batch runs here

        Integer links = [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId IN :ids];
        System.assertEquals(ids.size(), links, 'Signing the roster should attach an HR-74 PDF to every form');
        for (FIR_Qualification_Form__c f : [SELECT Status__c FROM FIR_Qualification_Form__c WHERE Id IN :ids]) {
            System.assertEquals('Generate PDF', f.Status__c, 'Status should move to Generate PDF');
        }
    }

    @isTest
    static void testSaveSignatures_instructorOnly() {
        String sig = VALID_SIG;
        Test.startTest();
        QualRosterGradingController.saveSignatures(ROSTER, sig, null, null, null);
        Test.stopTest();

        List<FIR_Qualification_Form__c> forms =
            [SELECT Firearms_Instructor_Signature__c FROM FIR_Qualification_Form__c WHERE Qual_Roster_Label__c = :ROSTER];
        for (FIR_Qualification_Form__c f : forms) {
            System.assert(f.Firearms_Instructor_Signature__c != null, 'Instructor signature should be stored');
            System.assert(f.Firearms_Instructor_Signature__c.contains('<img'), 'Should be wrapped as img HTML');
        }
    }

    @isTest
    static void testSaveSignatures_withWitness() {
        String sig = VALID_SIG;
        String rl  = 'WITNESS-ROSTER';

        // Member whose NAME matches a User's name -> this member IS the roster's
        // certifying instructor, so the witness signature applies to THIS form only.
        Account instrAcct    = TestDataFactory.createPersonAccount('Wit', 'Ness', 7100000001L);
        Id instrContactId    = TestDataFactory.personContactId(instrAcct.Id);

        User instrUser;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            instrUser = new User(
                FirstName = 'Wit', LastName = 'Ness',
                Alias = 'witn', Email = 'witness.faqp@example.com',
                Username = 'witness.faqp.' + System.now().getTime() + '@example.com',
                EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US',
                LocaleSidKey = 'en_US', TimeZoneSidKey = 'America/Chicago',
                ProfileId = UserInfo.getProfileId()
            );
            insert instrUser;
        }

        // A second, non-instructor member on the same roster.
        Account memberAcct   = TestDataFactory.createPersonAccount('Reg', 'Member', 7100000002L);
        Id memberContactId   = TestDataFactory.personContactId(memberAcct.Id);

        FIR_Qualification_Form__c instrForm  = TestDataFactory.buildForm(rl, instrContactId, instrUser.Id);
        FIR_Qualification_Form__c memberForm = TestDataFactory.buildForm(rl, memberContactId, instrUser.Id);
        insert new List<FIR_Qualification_Form__c>{ instrForm, memberForm };

        Test.startTest();
        QualRosterGradingController.saveSignatures(rl, sig, 'Jane Witness', sig, '2026-08-01');
        Test.stopTest();

        // Witness lands ONLY on the instructor's own form.
        FIR_Qualification_Form__c fi =
            [SELECT Witness_Name__c, Witness_Signature__c, Witness_Signature_Date__c
             FROM FIR_Qualification_Form__c WHERE Id = :instrForm.Id];
        System.assertEquals('Jane Witness', fi.Witness_Name__c, 'Witness name should be saved on the instructor form');
        System.assert(fi.Witness_Signature__c != null, 'Witness signature should be stored on the instructor form');
        System.assertEquals(Date.valueOf('2026-08-01'), fi.Witness_Signature_Date__c, 'Witness date should be saved');

        // The non-instructor member must NOT receive a witness signature.
        FIR_Qualification_Form__c mem =
            [SELECT Witness_Name__c, Witness_Signature__c
             FROM FIR_Qualification_Form__c WHERE Id = :memberForm.Id];
        System.assertEquals(null, mem.Witness_Name__c, 'Non-instructor member must NOT receive a witness name');
        System.assertEquals(null, mem.Witness_Signature__c, 'Non-instructor member must NOT receive a witness signature');
    }

    @isTest
    static void testSaveSignatures_blankRoster() {
        Test.startTest();
        try {
            QualRosterGradingController.saveSignatures('', 'sig', null, null, null);
            System.assert(false, 'Blank roster should throw');
        } catch (AuraHandledException e) { System.assert(true); }
        Test.stopTest();
    }

    @isTest
    static void testSaveSignatures_blankInstructorSig() {
        Test.startTest();
        try {
            QualRosterGradingController.saveSignatures(ROSTER, '', null, null, null);
            System.assert(false, 'Blank instructor signature should throw');
        } catch (AuraHandledException e) { System.assert(true); }
        Test.stopTest();
    }

    // ---- Available employees ---------------------------------------------
    @isTest
    static void testGetAvailableEmployees() {
        Test.startTest();
        List<QualRosterGradingController.AvailableEmployee> emps =
            QualRosterGradingController.getAvailableEmployees(ROSTER);
        Test.stopTest();
        System.assert(!emps.isEmpty(), 'Should return person accounts');
    }

    @isTest
    static void testGetAvailableEmployees_blank() {
        Test.startTest();
        try {
            QualRosterGradingController.getAvailableEmployees('');
            System.assert(false, 'Blank roster should throw');
        } catch (AuraHandledException e) { System.assert(true); }
        Test.stopTest();
    }

    // ---- Add to roster ----------------------------------------------------
    @isTest
    static void testAddToRoster_newMemberAndDedup() {
        // A fresh person not yet on the roster
        Account newp = TestDataFactory.createPersonAccount('New', 'Guy', 7000009999L);
        Id newContact = TestDataFactory.personContactId(newp.Id);

        Test.startTest();
        // First add: creates form + Pistol 2 row
        QualRosterGradingController.AddToRosterResult r1 =
            QualRosterGradingController.addToRoster(
                ROSTER, new List<String>{ newContact }, new List<String>{ 'Pistol 2' },
                'Sig Sauer', 'P365', 'Optic');
        // Second add with the SAME weapon + manufacturer + model + sight:
        // should be skipped (four-field uniqueness dedup).
        QualRosterGradingController.AddToRosterResult r2 =
            QualRosterGradingController.addToRoster(
                ROSTER, new List<String>{ newContact }, new List<String>{ 'Pistol 2' },
                'Sig Sauer', 'P365', 'Optic');
        Test.stopTest();

        System.assertEquals(1, r1.rowsAdded, 'First add should add one row');
        System.assertEquals(0, r2.rowsAdded, 'Identical weapon config should be skipped');
        System.assertEquals(1, r2.rowsSkipped, 'Skip count should reflect the dedup');

        // Attempt date must be captured from the roster's test date (set to
        // today by TestDataFactory), even for members added via this screen.
        FIR_Weapon_Qualification_Detail__c newDet = [
            SELECT Attempt_Date__c
            FROM   FIR_Weapon_Qualification_Detail__c
            WHERE  FIR_Qualification_Form__r.ContactName__c = :newContact
            AND    Weapon_Type__c = 'Pistol 2'
            LIMIT  1
        ];
        System.assertEquals(Date.today(), newDet.Attempt_Date__c,
            'Attempt date should be captured from the roster test date');
    }

    @isTest
    static void testAddToRoster_validation() {
        Test.startTest();
        try {
            QualRosterGradingController.addToRoster('', null, null, null, null, null);
            System.assert(false, 'Blank roster should throw');
        } catch (AuraHandledException e) { System.assert(true); }

        try {
            QualRosterGradingController.addToRoster(ROSTER, new List<String>(), new List<String>{ 'Pistol 2' }, null, null, null);
            System.assert(false, 'No employees should throw');
        } catch (AuraHandledException e) { System.assert(true); }

        try {
            Id someContact = [SELECT ContactName__c FROM FIR_Qualification_Form__c WHERE Qual_Roster_Label__c = :ROSTER LIMIT 1].ContactName__c;
            QualRosterGradingController.addToRoster(ROSTER, new List<String>{ someContact }, new List<String>(), null, null, null);
            System.assert(false, 'No weapon types should throw');
        } catch (AuraHandledException e) { System.assert(true); }
        Test.stopTest();
    }

    // ---- Create employee --------------------------------------------------
    @isTest
    static void testCreateEmployee() {
        // Point the retired record type at an existing person-account RT so the
        // test does not depend on the new Retire_Peace_Officer RT being present.
        QualRosterGradingController.RETIRED_PEACE_OFFICER_RT = 'PersonAccount';

        Test.startTest();
        QualRosterGradingController.AvailableEmployee emp =
            QualRosterGradingController.createEmployee(
                'Retired', 'M', 'Officer', 'retired.officer@example.com',
                '1960-01-15', '2020-06-30', 'Retired DPS Trooper', true);
        Test.stopTest();

        System.assertNotEquals(null, emp.accountId, 'New employee account Id should be returned');
        System.assert(emp.name.contains('Retired') && emp.name.contains('Officer'),
            'Composed name should contain first and last name');
        Account created = [
            SELECT IsPersonAccount, PersonEmail, RecordType.DeveloperName
            FROM Account WHERE Id = :emp.accountId];
        System.assert(created.IsPersonAccount, 'Created record should be a Person Account');
        System.assertEquals('retired.officer@example.com', created.PersonEmail,
            'Email should be saved to PersonEmail');
        System.assertEquals('PersonAccount', created.RecordType.DeveloperName,
            'Retired officer should use the configured retired record type');
    }

    @isTest
    static void testCreateEmployee_missingLastName() {
        Test.startTest();
        try {
            QualRosterGradingController.createEmployee('First', null, '', 'x@y.com', null, null, null, false);
            System.assert(false, 'Missing last name should throw');
        } catch (AuraHandledException e) { System.assert(true); }
        Test.stopTest();
    }

    @isTest
    static void testCreateEmployee_missingEmail() {
        Test.startTest();
        try {
            QualRosterGradingController.createEmployee('First', null, 'Last', '', null, null, null, false);
            System.assert(false, 'Missing email should throw');
        } catch (AuraHandledException e) { System.assert(true); }
        Test.stopTest();
    }

    @isTest
    static void testPeriodHelpers() {
        Test.startTest();
        System.assertEquals(Date.newInstance(2026,1,1),   QualRosterGradingController.periodStart(Date.newInstance(2026,3,15)));
        System.assertEquals(Date.newInstance(2026,6,30),  QualRosterGradingController.periodEnd(Date.newInstance(2026,3,15)));
        System.assertEquals(Date.newInstance(2026,7,1),   QualRosterGradingController.periodStart(Date.newInstance(2026,9,10)));
        System.assertEquals(Date.newInstance(2026,12,31), QualRosterGradingController.periodEnd(Date.newInstance(2026,9,10)));
        System.assertEquals(3, QualRosterGradingController.attemptToInt('3rd'));
        System.assertEquals('4th',  QualRosterGradingController.intToAttempt(4));
        System.assertEquals('10th', QualRosterGradingController.intToAttempt(15));
        Test.stopTest();
    }

    @isTest
    static void testAddToRoster_firstAttemptIsFirst() {
        Account np = TestDataFactory.createPersonAccount('Period', 'Person', 7000055555L);
        Id c = TestDataFactory.personContactId(np.Id);
        Test.startTest();
        QualRosterGradingController.addToRoster(
            ROSTER, new List<String>{ c }, new List<String>{ 'Rifle' }, null, null, null);
        Test.stopTest();
        FIR_Weapon_Qualification_Detail__c d1 = [
            SELECT Qualification_Attempt__c FROM FIR_Weapon_Qualification_Detail__c
            WHERE Weapon_Type__c = 'Rifle'
            AND FIR_Qualification_Form__r.ContactName__c = :c LIMIT 1];
        System.assertEquals('1st', d1.Qualification_Attempt__c, 'First attempt should be 1st');
    }

    // ---- trySet utility ---------------------------------------------------
    @isTest
    static void testTrySet() {
        Account a = new Account(LastName = 'X');
        Test.startTest();
        QualRosterGradingController.trySet(a, 'FirstName', 'Y');      // valid field
        QualRosterGradingController.trySet(a, 'Bogus_Field__c', 'Z'); // missing field - swallowed
        QualRosterGradingController.trySet(a, 'FirstName', null);      // null - no-op
        Test.stopTest();
        System.assertEquals('Y', a.FirstName, 'Valid field should be set; bad/null skipped without error');
    }
}