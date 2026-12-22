public class FAQPFormPDFExtension {

    public ApexPages.StandardSetController setCon { get; set; }
   
    public FAQPFormPDFExtension (ApexPages.StandardSetController controller) {
        setCon = controller;
       
          setCon.addFields(new List<String>{ 'Name' });
   //       setCon.addFields(new List<String>{ 'Firearms_Instructor__c' });
   //       setCon.addFields(new List<String>{ 'Light_Condition__c' });
   //       setCon.addFields(new List<String>{ 'Location__c' });
   //       setCon.addFields(new List<String>{ 'Test_Date__c' });
   //       setCon.addFields(new List<String>{ 'Qualification_Attempt__c' });
      //    setCon.addFields(new List<String>{ 'RecordTypeId' });
       
        // Add fields needed (minimal for attachment; the single PDF page queries its own fields)
       // setCon.addFields(new List<String>{ 'FIR_Qualification_FormNumber' });
    }
   
    // Action to generate and attach PDFs (called from VF mass-action page)
    public PageReference generateAndAttachPDFs() {
        List<FIR_Qualification_Form__c> selectedForms = (List<FIR_Qualification_Form__c>) setCon.getSelected();

        if (selectedForms.isEmpty()) {
            ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.ERROR, 'No Fire Arms Qualification Forms selected. Please select at least one Fire Arms Qualification Form.'));
            return null;
        }

        Set<Id> formIds = new Map<Id, FIR_Qualification_Form__c>(selectedForms).keySet();
        try {
            PdfResult result = generateAndAttach(formIds);
            for (String err : result.errors.values()) {
                ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.ERROR, err));
            }
            if (!result.successIds.isEmpty()) {
                ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.CONFIRM, 'PDFs generated and attached successfully to ' + result.successIds.size() + ' FIR_Qualification_Form(s).'));
            }
        } catch (Exception e) {
            ApexPages.addMessage(new ApexPages.Message(ApexPages.Severity.ERROR, 'Error attaching PDFs: ' + e.getMessage()));
        }
        return null; // Stay on page to show messages
    }

    // -----------------------------------------------------------------------
    // Shared PDF logic - used by the VF mass action above and by
    // FAQPFormPdfBatch (auto-generation after the roster is signed).
    // Renders FAQPFormPage (HR-74) for each form, attaches it as a File and
    // moves the form to 'Generate PDF' (never downgrades 'Sent to HR').
    // getContentAsPDF counts as a callout: call this in a transaction with no
    // uncommitted DML before it (VF action, or a batch with AllowsCallouts).
    // -----------------------------------------------------------------------
    public class PdfResult {
        public Set<Id>         successIds = new Set<Id>();
        public Map<Id, String> errors     = new Map<Id, String>();
    }

    public static PdfResult generateAndAttach(Set<Id> formIds) {
        PdfResult result = new PdfResult();
        if (formIds == null || formIds.isEmpty()) return result;

        List<FIR_Qualification_Form__c> forms = [
            SELECT Id, Name, Status__c
            FROM   FIR_Qualification_Form__c
            WHERE  Id IN :formIds
        ];

        // 1) Render every PDF first (callouts) - no DML until all are done.
        List<ContentVersion>            filesToInsert = new List<ContentVersion>();
        List<FIR_Qualification_Form__c> fileForms     = new List<FIR_Qualification_Form__c>(); // same order as filesToInsert
        for (FIR_Qualification_Form__c f : forms) {
            PageReference pdfPage = Page.FAQPFormPage;
            pdfPage.getParameters().put('id', f.Id);
            Blob pdfBlob;
            try {
                pdfBlob = !Test.isRunningTest() ? pdfPage.getContentAsPDF() : Blob.valueOf('Test PDF');
            } catch (Exception e) {
                result.errors.put(f.Id, 'Error generating PDF for ' + f.Name + ': ' + e.getMessage());
                continue;
            }
            ContentVersion cv = new ContentVersion();
            cv.Title          = 'FIR_Qualification_Form Report - ' + f.Name;
            cv.PathOnClient   = 'FIR_Qualification_Form_Report_' + f.Name + '.pdf';
            cv.VersionData    = pdfBlob;
            cv.IsMajorVersion = true;
            filesToInsert.add(cv);
            fileForms.add(f);
        }
        if (filesToInsert.isEmpty()) return result;

        // 2) Save the files and link each one to its form.
        insert filesToInsert;

        Map<Id, Id> docIdByVersionId = new Map<Id, Id>();
        for (ContentVersion cv : [
            SELECT Id, ContentDocumentId FROM ContentVersion WHERE Id IN :filesToInsert
        ]) {
            docIdByVersionId.put(cv.Id, cv.ContentDocumentId);
        }

        List<ContentDocumentLink>       links         = new List<ContentDocumentLink>();
        List<FIR_Qualification_Form__c> statusUpdates = new List<FIR_Qualification_Form__c>();
        for (Integer i = 0; i < filesToInsert.size(); i++) {
            FIR_Qualification_Form__c f = fileForms[i];
            links.add(new ContentDocumentLink(
                LinkedEntityId    = f.Id,
                ContentDocumentId = docIdByVersionId.get(filesToInsert[i].Id),
                ShareType         = 'V',
                Visibility        = 'AllUsers'
            ));
            if (f.Status__c != 'Sent to HR') {
                statusUpdates.add(new FIR_Qualification_Form__c(Id = f.Id, Status__c = 'Generate PDF'));
            }
            result.successIds.add(f.Id);
        }
        insert links;
        if (!statusUpdates.isEmpty()) update statusUpdates;
        return result;
    }
}