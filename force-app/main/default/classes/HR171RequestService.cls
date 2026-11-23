/**
 * After a supervisor replies YES, send one email PER employee to the SUPERVISOR,
 * each carrying the HR-171 form. The supervisor prints it; the employee fills the
 * hard copy and emails it back on the same thread.
 *
 * The HR-171 file is attached automatically if a Static Resource named 'HR171_Form'
 * exists; until then the email is sent without the attachment and says so.
 */
public with sharing class HR171RequestService {

    public static Integer sendForBatch(String batchToken, String supervisorEmail) {
        if (String.isBlank(batchToken) || String.isBlank(supervisorEmail)) return 0;

        List<Case> cases = [
            SELECT Id, CaseNumber, Account.Name, Availability_Supervisor_Email__c, HR171_Sent__c
            FROM Case
            WHERE Availability_Batch_Token__c = :batchToken AND HR171_Sent__c = false
        ];
        if (cases.isEmpty()) return 0;

        // Optional HR-171 attachment.
        Messaging.EmailFileAttachment efa;
        List<StaticResource> sr = [SELECT Body, ContentType FROM StaticResource WHERE Name = 'HR171_Form' LIMIT 1];
        if (!sr.isEmpty()) {
            efa = new Messaging.EmailFileAttachment();
            efa.setFileName('HR-171.pdf');
            efa.setBody(sr[0].Body);
            efa.setContentType(sr[0].ContentType);
        }
        String inbox = Label.Availability_Reply_To_Address;

        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        for (Case c : cases) {
            // authorise against the address we originally sent the request to
            if (c.Availability_Supervisor_Email__c == null
                || c.Availability_Supervisor_Email__c.toLowerCase() != supervisorEmail.toLowerCase()) continue;

            Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
            m.setToAddresses(new List<String>{ supervisorEmail });
            m.setSaveAsActivity(false);
            if (String.isNotBlank(inbox) && inbox != 'not-configured') m.setReplyTo(inbox);
            m.setSubject('HR-171 form - ' + c.Account.Name + ' (Case ' + c.CaseNumber + ')');

            String note = (efa == null)
                ? '<p style="color:#b00;">[HR-171 form not yet configured - attachment will follow.]</p>' : '';
            m.setHtmlBody(
                '<div style="font-family:Arial,sans-serif;font-size:14px;color:#222;">'
              + '<p>Please print the attached HR-171 form and give it to <b>' + c.Account.Name + '</b> (Case ' + c.CaseNumber + ').</p>'
              + '<p>Once the employee has completed it, reply to this email with the filled copy.</p>'
              + note + '</div>');
            m.setPlainTextBody('Please print the attached HR-171 form for ' + c.Account.Name
              + ' (Case ' + c.CaseNumber + '). Reply to this email with the completed copy.');
            if (efa != null) m.setFileAttachments(new List<Messaging.EmailFileAttachment>{ efa });
            mails.add(m);
        }
        if (mails.isEmpty()) return 0;

        Messaging.sendEmail(mails, false);

        List<Case> toUpdate = new List<Case>();
        for (Case c : cases) {
            if (c.Availability_Supervisor_Email__c != null
                && c.Availability_Supervisor_Email__c.toLowerCase() == supervisorEmail.toLowerCase()) {
                toUpdate.add(new Case(Id = c.Id, HR171_Sent__c = true, Availability_Request_Status__c = 'HR-171 Sent'));
            }
        }
        if (!toUpdate.isEmpty()) update toUpdate;
        return toUpdate.size();
    }
}
