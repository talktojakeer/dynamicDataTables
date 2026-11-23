/**
 * Inbound handler for the supervisor's YES/NO reply.
 *
 * The reply body carries a ref token, e.g.  "YES  [ref:ab12...]".
 * - Find the batch by Availability_Batch_Token__c.
 * - Only act if the sender matches Availability_Supervisor_Email__c on the batch.
 * - YES -> mark the batch confirmed and send HR-171 emails (to the supervisor).
 * - NO  -> mark the batch declined.
 */
global without sharing class AvailabilityReplyHandler implements Messaging.InboundEmailHandler {

    static final Pattern REF   = Pattern.compile('(?i)ref:\\s*([a-f0-9]{8,})');
    static final Pattern YESP  = Pattern.compile('(?mi)\\bYES\\b');
    static final Pattern NOP   = Pattern.compile('(?mi)\\bNO\\b');

    global Messaging.InboundEmailResult handleInboundEmail(Messaging.InboundEmail email,
                                                           Messaging.InboundEnvelope envelope) {
        Messaging.InboundEmailResult result = new Messaging.InboundEmailResult();
        result.success = true;

        String sender = (envelope != null && envelope.fromAddress != null) ? envelope.fromAddress.toLowerCase() : '';
        String body = String.isNotBlank(email.plainTextBody) ? email.plainTextBody : email.htmlBody;
        String subject = email.subject == null ? '' : email.subject;
        if (String.isBlank(body)) body = '';

        // token can be in body or subject
        String token = extractToken(body);
        if (token == null) token = extractToken(subject);
        if (token == null) return result; // not one of our YES/NO replies

        // decide YES/NO from the top of the reply (before quoted history)
        String head = body.length() > 400 ? body.substring(0, 400) : body;
        Boolean yes = YESP.matcher(head).find();
        Boolean no  = NOP.matcher(head).find();
        String decision = (yes && !no) ? 'Yes' : (no && !yes ? 'No' : null);
        if (decision == null) return result; // ambiguous - ignore

        List<Case> batch = [
            SELECT Id, Availability_Supervisor_Email__c
            FROM Case WHERE Availability_Batch_Token__c = :token
        ];
        if (batch.isEmpty()) return result;

        // authorise: sender must match the address we sent to
        String authEmail = null;
        List<Case> mine = new List<Case>();
        for (Case c : batch) {
            String to = c.Availability_Supervisor_Email__c == null ? '' : c.Availability_Supervisor_Email__c.toLowerCase();
            if (to != '' && to == sender) { mine.add(c); authEmail = c.Availability_Supervisor_Email__c; }
        }
        if (mine.isEmpty()) return result; // unauthorised sender

        List<Case> toUpdate = new List<Case>();
        for (Case c : mine) {
            toUpdate.add(new Case(
                Id = c.Id,
                Availability_Confirmation__c     = decision,
                Availability_Responded_Date__c   = Datetime.now(),
                Availability_Request_Status__c   = 'Responded'
            ));
        }
        try { update toUpdate; } catch (Exception e) { System.debug('YES/NO update failed: ' + e.getMessage()); }

        if (decision == 'Yes') {
            try { HR171RequestService.sendForBatch(token, authEmail); }
            catch (Exception e) { System.debug('HR-171 send failed: ' + e.getMessage()); }
        }
        return result;
    }

    private String extractToken(String text) {
        if (String.isBlank(text)) return null;
        Matcher m = REF.matcher(text);
        return m.find() ? m.group(1).toLowerCase() : null;
    }
}
