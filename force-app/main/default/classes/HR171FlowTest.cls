@isTest
private class HR171FlowTest {

    private static Id caseRtId() {
        return Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('MSA_Drug_Test').getRecordTypeId();
    }

    // supervisor Person Account with an email + N employees reporting to them
    private static Map<String,Object> setup(Integer employeeCount, String supEmail) {
        Account sup = TestDataFactory.buildPersonAccount('Sup', 'Boss', 7900000001L);
        sup.PersonEmail = supEmail;
        insert sup;
        Id supCon = [SELECT PersonContactId FROM Account WHERE Id = :sup.Id].PersonContactId;

        List<Account> emps = new List<Account>();
        for (Integer i = 0; i < employeeCount; i++) {
            Account e = TestDataFactory.buildPersonAccount('Emp', 'N' + i, 7900000010L + i);
            e.PersonReportsToId = supCon;
            emps.add(e);
        }
        insert emps;

        List<Id> caseIds = new List<Id>();
        for (Account e : emps) {
            Case c = new Case(AccountId = e.Id, RecordTypeId = caseRtId(), Status = 'New',
                Drug_Test_Type__c = 'Random', Selection_Date__c = Date.today().addDays(3), Subject = 'Random Drug Test');
            insert c; caseIds.add(c.Id);
        }
        return new Map<String,Object>{ 'caseIds' => caseIds };
    }

    private static Messaging.InboundEmail reply(String body, String subject) {
        Messaging.InboundEmail e = new Messaging.InboundEmail();
        e.plainTextBody = body; e.subject = subject; return e;
    }
    private static Messaging.InboundEnvelope env(String from) {
        Messaging.InboundEnvelope en = new Messaging.InboundEnvelope(); en.fromAddress = from; return en;
    }
    private static String batchTokenOf(List<Id> ids) {
        return [SELECT Availability_Batch_Token__c FROM Case WHERE Id = :ids[0]].Availability_Batch_Token__c;
    }

    @isTest
    static void oneEmailPerSupervisorWithBatchToken() {
        List<Id> ids = (List<Id>) setup(3, 'boss@example.com').get('caseIds');
        Test.startTest();
        AvailabilityRequestService.RequestResult r = AvailabilityRequestService.sendRequests(ids);
        System.assertEquals(1, Limits.getEmailInvocations(), 'Three employees, one supervisor => one email');
        Test.stopTest();
        System.assertEquals(1, r.supervisorsEmailed);
        Set<String> tokens = new Set<String>();
        for (Case c : [SELECT Availability_Batch_Token__c, Availability_Request_Status__c FROM Case WHERE Id IN :ids]) {
            System.assertEquals('Requested', c.Availability_Request_Status__c);
            tokens.add(c.Availability_Batch_Token__c);
        }
        System.assertEquals(1, tokens.size(), 'All cases share one batch token');
    }

    @isTest
    static void yesReplyConfirmsAndSendsHR171() {
        List<Id> ids = (List<Id>) setup(2, 'boss@example.com').get('caseIds');
        AvailabilityRequestService.sendRequests(ids);
        String token = batchTokenOf(ids);

        Test.startTest();
        new AvailabilityReplyHandler().handleInboundEmail(
            reply('YES  [ref:' + token + ']', 'RE: request'), env('boss@example.com'));
        Test.stopTest();

        for (Case c : [SELECT Availability_Confirmation__c, HR171_Sent__c, Availability_Request_Status__c
                       FROM Case WHERE Id IN :ids]) {
            System.assertEquals('Yes', c.Availability_Confirmation__c);
            System.assertEquals(true, c.HR171_Sent__c, 'YES should send HR-171 and flag the case');
            System.assertEquals('HR-171 Sent', c.Availability_Request_Status__c);
        }
    }

    @isTest
    static void noReplyDeclinesAndSkipsHR171() {
        List<Id> ids = (List<Id>) setup(2, 'boss@example.com').get('caseIds');
        AvailabilityRequestService.sendRequests(ids);
        String token = batchTokenOf(ids);

        new AvailabilityReplyHandler().handleInboundEmail(
            reply('NO  [ref:' + token + ']', 'RE: request'), env('boss@example.com'));

        for (Case c : [SELECT Availability_Confirmation__c, HR171_Sent__c FROM Case WHERE Id IN :ids]) {
            System.assertEquals('No', c.Availability_Confirmation__c);
            System.assertEquals(false, c.HR171_Sent__c, 'NO must not send HR-171');
        }
    }

    @isTest
    static void wrongSenderIgnored() {
        List<Id> ids = (List<Id>) setup(1, 'boss@example.com').get('caseIds');
        AvailabilityRequestService.sendRequests(ids);
        String token = batchTokenOf(ids);

        new AvailabilityReplyHandler().handleInboundEmail(
            reply('YES [ref:' + token + ']', 'RE'), env('stranger@example.com'));

        System.assertEquals('Requested',
            [SELECT Availability_Request_Status__c FROM Case WHERE Id = :ids[0]].Availability_Request_Status__c,
            'Unauthorised sender must not change the batch');
    }

    @isTest
    static void noTokenIsNoop() {
        Messaging.InboundEmailResult res = new AvailabilityReplyHandler().handleInboundEmail(
            reply('Thanks!', 'hi'), env('whoever@example.com'));
        System.assertEquals(true, res.success);
    }
}
