/**
 * When a Random Drug Test selection creates Cases, send ONE email per supervisor
 * with YES / NO buttons (mailto). All of that supervisor's Cases share one batch
 * token so the reply can be matched back. The supervisor's single answer is a
 * go/no-go for the whole group.
 *
 * Supervisor = employee Person Account's PersonReportsToId (a Contact); email goes
 * to that Contact's Email.
 */
public with sharing class AvailabilityRequestService {

    @TestVisible static final String STATUS_REQUESTED = 'Requested';

    public class RequestResult {
        public Integer supervisorsEmailed = 0;
        public Integer casesRequested = 0;
        public Integer casesSkipped = 0;
        public List<String> skippedReasons = new List<String>();
    }

    public static RequestResult sendRequests(List<Id> caseIds) {
        RequestResult res = new RequestResult();
        if (caseIds == null || caseIds.isEmpty()) return res;

        List<Case> cases = [
            SELECT Id, CaseNumber, Selection_Date__c, Account.Name, Account.PersonReportsToId
            FROM Case WHERE Id IN :caseIds
        ];

        Set<Id> supContactIds = new Set<Id>();
        for (Case c : cases) if (c.Account.PersonReportsToId != null) supContactIds.add(c.Account.PersonReportsToId);
        Map<Id, Contact> supervisors = new Map<Id, Contact>([
            SELECT Id, FirstName, LastName, Email FROM Contact WHERE Id IN :supContactIds
        ]);

        Map<Id, List<Case>> bySupervisor = new Map<Id, List<Case>>();
        for (Case c : cases) {
            Contact sup = supervisors.get(c.Account.PersonReportsToId);
            if (sup == null) {
                res.casesSkipped++; res.skippedReasons.add(c.CaseNumber + ': employee has no supervisor');
            } else if (String.isBlank(sup.Email)) {
                res.casesSkipped++; res.skippedReasons.add(c.CaseNumber + ': supervisor ' + sup.LastName + ' has no email');
            } else {
                if (!bySupervisor.containsKey(sup.Id)) bySupervisor.put(sup.Id, new List<Case>());
                bySupervisor.get(sup.Id).add(c);
            }
        }
        if (bySupervisor.isEmpty()) return res;

        // One batch token per supervisor, shared across that supervisor's Cases.
        Map<Id, String> batchTokenBySup = new Map<Id, String>();
        for (Id supId : bySupervisor.keySet()) {
            batchTokenBySup.put(supId, EncodingUtil.convertToHex(Crypto.generateAesKey(128)));
        }

        List<Messaging.SingleEmailMessage> mails = new List<Messaging.SingleEmailMessage>();
        List<Id> order = new List<Id>();
        for (Id supId : bySupervisor.keySet()) {
            mails.add(buildEmail(supervisors.get(supId), bySupervisor.get(supId), batchTokenBySup.get(supId)));
            order.add(supId);
        }
        List<Messaging.SendEmailResult> sendResults = Messaging.sendEmail(mails, false);

        List<Case> toUpdate = new List<Case>();
        Datetime now = Datetime.now();
        for (Integer i = 0; i < sendResults.size(); i++) {
            Id supId = order[i];
            if (sendResults[i].isSuccess()) {
                res.supervisorsEmailed++;
                for (Case c : bySupervisor.get(supId)) {
                    toUpdate.add(new Case(
                        Id = c.Id,
                        Availability_Request_Status__c   = STATUS_REQUESTED,
                        Availability_Requested_Date__c   = now,
                        Availability_Supervisor_Email__c = supervisors.get(supId).Email,
                        Availability_Batch_Token__c      = batchTokenBySup.get(supId)
                    ));
                    res.casesRequested++;
                }
            } else {
                for (Case c : bySupervisor.get(supId)) {
                    res.casesSkipped++;
                    res.skippedReasons.add(c.CaseNumber + ': email failed - ' + sendResults[i].getErrors()[0].getMessage());
                }
            }
        }
        if (!toUpdate.isEmpty()) update toUpdate;
        return res;
    }

    private static Messaging.SingleEmailMessage buildEmail(Contact sup, List<Case> supCases, String batchToken) {
        String inbox = Label.Availability_Reply_To_Address; // the Email Services address
        String subject = Label.Availability_Request_Subject;

        // mailto buttons: prefilled reply to the inbound address, body carries YES/NO + ref token.
        String replySubject = 'RE: ' + subject + ' [ref:' + batchToken + ']';
        String yesHref = buildMailto(inbox, replySubject, 'YES  [ref:' + batchToken + ']');
        String noHref  = buildMailto(inbox, replySubject, 'NO  [ref:' + batchToken + ']');

        String rows = '';
        for (Case c : supCases) {
            rows += '<tr><td style="padding:4px 10px;border-bottom:1px solid #eee;">' + c.CaseNumber
                 + '</td><td style="padding:4px 10px;border-bottom:1px solid #eee;">' + c.Account.Name + '</td></tr>';
        }
        String greeting = 'Hello ' + (String.isBlank(sup.FirstName) ? '' : sup.FirstName + ' ') + sup.LastName + ',';

        String html =
            '<div style="font-family:Arial,sans-serif;font-size:14px;color:#222;">'
          + '<p>' + greeting + '</p>'
          + '<p>' + Label.Availability_Request_Intro + '</p>'
          + '<table style="border-collapse:collapse;margin:10px 0;">'
          + '<tr><th style="text-align:left;padding:4px 10px;border-bottom:2px solid #ccc;">Case</th>'
          + '<th style="text-align:left;padding:4px 10px;border-bottom:2px solid #ccc;">Employee</th></tr>'
          + rows + '</table>'
          + '<p>Please confirm whether to proceed:</p>'
          + '<p>'
          + '<a href="' + yesHref + '" style="background:#1a7a3c;color:#fff;text-decoration:none;'
          + 'padding:10px 22px;border-radius:4px;margin-right:10px;">YES &ndash; Proceed</a>'
          + '<a href="' + noHref + '" style="background:#b00;color:#fff;text-decoration:none;'
          + 'padding:10px 22px;border-radius:4px;">NO</a>'
          + '</p>'
          + '<p style="color:#666;font-size:12px;">Clicking a button opens a reply &ndash; just press Send. '
          + 'If the buttons do not work, reply to this email with the single word YES or NO.</p>'
          + '</div>';

        String plain = greeting + '\n\n' + Label.Availability_Request_Intro + '\n\n'
          + 'Reply to this email with the single word YES or NO. Ref:' + batchToken;

        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setToAddresses(new List<String>{ sup.Email });
        m.setSaveAsActivity(false);
        if (String.isNotBlank(inbox) && inbox != 'not-configured') m.setReplyTo(inbox);
        m.setSubject(subject);
        m.setHtmlBody(html);
        m.setPlainTextBody(plain);
        return m;
    }

    private static String buildMailto(String inbox, String subject, String body) {
        String addr = (String.isBlank(inbox) || inbox == 'not-configured') ? '' : inbox;
        return 'mailto:' + addr
             + '?subject=' + EncodingUtil.urlEncode(subject, 'UTF-8').replace('+', '%20')
             + '&body='    + EncodingUtil.urlEncode(body, 'UTF-8').replace('+', '%20');
    }
}
