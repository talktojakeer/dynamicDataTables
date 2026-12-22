
@isTest
private class FAQPFormPdfBatchTest {

    private static final String ROSTER = 'PDF-BATCH-ROSTER';

    @testSetup
    static void setup() {
        List<Account> people = TestDataFactory.createPersonAccounts(3, false);
        List<Id> contactIds = new List<Id>();
        for (Account a : people) contactIds.add(TestDataFactory.personContactId(a.Id));
        TestDataFactory.createForms(ROSTER, contactIds, TestDataFactory.currentUserId());
    }

    private static Set<Id> formIds() {
        return new Map<Id, FIR_Qualification_Form__c>([
            SELECT Id FROM FIR_Qualification_Form__c WHERE Qual_Roster_Label__c = :ROSTER
        ]).keySet();
    }

    @isTest
    static void testBatchGeneratesAndLinksPdfs() {
        Set<Id> ids = formIds();
        // One form already sent to HR must not be downgraded.
        Id sentId = new List<Id>(ids)[0];
        update new FIR_Qualification_Form__c(Id = sentId, Status__c = 'Sent to HR');

        Test.startTest();
        Id jobId = FAQPFormPdfBatch.run(ids);
        Test.stopTest();

        System.assertNotEquals(null, jobId, 'Batch should be started');
        List<ContentDocumentLink> links = [
            SELECT Id, LinkedEntityId FROM ContentDocumentLink WHERE LinkedEntityId IN :ids
        ];
        System.assertEquals(ids.size(), links.size(), 'One PDF linked per form');

        for (FIR_Qualification_Form__c f : [
            SELECT Id, Status__c FROM FIR_Qualification_Form__c WHERE Id IN :ids
        ]) {
            if (f.Id == sentId) {
                System.assertEquals('Sent to HR', f.Status__c, 'Sent to HR is not downgraded');
            } else {
                System.assertEquals('Generate PDF', f.Status__c, 'Status moves to Generate PDF');
            }
        }
    }

    @isTest
    static void testRunWithNoForms() {
        Test.startTest();
        Id jobId = FAQPFormPdfBatch.run(new Set<Id>());
        FAQPFormPDFExtension.PdfResult r = FAQPFormPDFExtension.generateAndAttach(null);
        Test.stopTest();
        System.assertEquals(null, jobId, 'No batch for an empty set');
        System.assert(r.successIds.isEmpty() && r.errors.isEmpty(), 'Empty result');
    }

    @isTest
    static void testExecuteAndFinishDirectly() {
        // Exercise execute/finish directly (stateful counters).
        Set<Id> ids = formIds();
        FAQPFormPdfBatch b = new FAQPFormPdfBatch(ids);
        List<FIR_Qualification_Form__c> scope = [
            SELECT Id FROM FIR_Qualification_Form__c WHERE Id IN :ids
        ];
        Test.startTest();
        b.execute(null, scope);
        b.finish(null);
        Test.stopTest();
        System.assertEquals(ids.size(), b.generated, 'All forms in scope generated');
        System.assert(b.failures.isEmpty(), 'No failures expected');
    }
}