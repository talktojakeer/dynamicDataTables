@isTest
private class AvailabilityFormControllerTest {

    private static Id caseRtId() {
        return Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName()
            .get('MSA_Drug_Test').getRecordTypeId();
    }

    private static Case makeCase(String token, Date expiry, String status) {
        Account emp = TestDataFactory.buildPersonAccount('Form', 'Emp', 7800000000L
            + Math.mod(Math.abs(Crypto.getRandomInteger()), 999999));
        insert emp;
        Case c = new Case(AccountId = emp.Id, RecordTypeId = caseRtId(), Status = 'New',
            Drug_Test_Type__c = 'Random', Selection_Date__c = Date.today().addDays(3),
            Availability_Request_Status__c = status,
            Availability_Token__c = token, Availability_Token_Expiry__c = expiry,
            Subject = 'Random Drug Test');
        insert c;
        return c;
    }

    private static AvailabilityFormController load(Id cId, String tok) {
        PageReference pr = Page.AvailabilityForm;
        pr.getParameters().put('c', cId == null ? '' : String.valueOf(cId));
        pr.getParameters().put('t', tok);
        Test.setCurrentPage(pr);
        AvailabilityFormController ctl = new AvailabilityFormController();
        ctl.init();
        return ctl;
    }

    @isTest
    static void validTokenSubmitsAvailable() {
        Case c = makeCase('tok123', Date.today().addDays(10), 'Requested');
        AvailabilityFormController ctl = load(c.Id, 'tok123');
        System.assertEquals(true, ctl.validLink);

        ctl.availability = 'Available';
        ctl.confirmation = 'Yes';
        ctl.comments = 'all good';
        ctl.submit();

        System.assertEquals(true, ctl.submitted);
        Case r = [SELECT Availability_Response__c, Availability_Confirmation__c,
                         Availability_Request_Status__c FROM Case WHERE Id = :c.Id];
        System.assertEquals('Available', r.Availability_Response__c);
        System.assertEquals('Responded', r.Availability_Request_Status__c);
    }

    @isTest
    static void notAvailableRequiresDates() {
        Case c = makeCase('tok456', Date.today().addDays(10), 'Requested');
        AvailabilityFormController ctl = load(c.Id, 'tok456');
        ctl.availability = 'Not Available';
        ctl.confirmation = 'Yes';
        ctl.submit();
        System.assertEquals(false, ctl.submitted, 'Missing dates should block submit');
        System.assertNotEquals(null, ctl.errorMessage);

        ctl.unavailableFrom = Date.today().addDays(1);
        ctl.unavailableTo   = Date.today().addDays(5);
        ctl.submit();
        System.assertEquals(true, ctl.submitted);
        Case r = [SELECT Unavailable_From__c, Unavailable_To__c FROM Case WHERE Id = :c.Id];
        System.assertEquals(Date.today().addDays(1), r.Unavailable_From__c);
    }

    @isTest
    static void wrongTokenIsRejected() {
        Case c = makeCase('right', Date.today().addDays(10), 'Requested');
        AvailabilityFormController ctl = load(c.Id, 'wrong');
        System.assertEquals(false, ctl.validLink);
    }

    @isTest
    static void expiredTokenIsRejected() {
        Case c = makeCase('old', Date.today().addDays(-1), 'Requested');
        AvailabilityFormController ctl = load(c.Id, 'old');
        System.assertEquals(false, ctl.validLink);
        System.assert(ctl.errorMessage.containsIgnoreCase('expired'));
    }

    @isTest
    static void missingParamsHandled() {
        AvailabilityFormController ctl = load(null, '');
        System.assertEquals(false, ctl.validLink);
    }
}
