
public with sharing class FAQPFormPdfBatch
        implements Database.Batchable<SObject>, Database.AllowsCallouts, Database.Stateful {

    public static final Integer BATCH_SIZE = 10;

    private final Set<Id> formIds;
    @TestVisible private Map<Id, String> failures = new Map<Id, String>();
    @TestVisible private Integer         generated = 0;

    public FAQPFormPdfBatch(Set<Id> formIds) {
        this.formIds = formIds != null ? formIds : new Set<Id>();
    }

    // Starts the batch for the given forms; returns the job Id (null if none).
    public static Id run(Set<Id> formIds) {
        if (formIds == null || formIds.isEmpty()) return null;
        return Database.executeBatch(new FAQPFormPdfBatch(formIds), BATCH_SIZE);
    }

    public Database.QueryLocator start(Database.BatchableContext bc) {
        Set<Id> ids = formIds;
        return Database.getQueryLocator([
            SELECT Id FROM FIR_Qualification_Form__c WHERE Id IN :ids
        ]);
    }

    public void execute(Database.BatchableContext bc, List<SObject> scope) {
        Set<Id> chunk = new Map<Id, SObject>(scope).keySet();
        try {
            FAQPFormPDFExtension.PdfResult r = FAQPFormPDFExtension.generateAndAttach(chunk);
            generated += r.successIds.size();
            failures.putAll(r.errors);
        } catch (Exception e) {
            for (Id fid : chunk) failures.put(fid, e.getMessage());
        }
    }

    public void finish(Database.BatchableContext bc) {
        System.debug(LoggingLevel.INFO, 'FAQPFormPdfBatch: ' + generated + ' PDF(s) generated, '
            + failures.size() + ' failed.');
        for (Id fid : failures.keySet()) {
            System.debug(LoggingLevel.ERROR, 'FAQPFormPdfBatch failed for ' + fid + ': ' + failures.get(fid));
        }
    }
}