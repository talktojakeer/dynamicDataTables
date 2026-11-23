/**
 * Controller for the public (Salesforce Site / guest) availability form.
 *
 * Security model:
 *  - Runs WITHOUT SHARING and binds only to primitive properties (never to Case
 *    fields on the page), so the guest user needs NO Case object/field access.
 *  - A Case is loaded only when the URL token matches Availability_Token__c AND
 *    the token has not expired. A guessed or stale link shows nothing.
 *
 * URL: /AvailabilityForm?c=<CaseId>&t=<token>
 */
public without sharing class AvailabilityFormController {

    // URL params
    private Id caseId;
    private String token;

    // State flags for the page
    public Boolean validLink        { get; private set; }
    public Boolean alreadyResponded { get; private set; }
    public Boolean submitted        { get; private set; }
    public String  errorMessage     { get; private set; }

    // Read-only display
    public String employeeName { get; private set; }

    // Form inputs (primitives, so no FLS on Case is needed for the guest)
    public String availability { get; set; }
    public String confirmation { get; set; }
    public Date   unavailableFrom { get; set; }
    public Date   unavailableTo   { get; set; }
    public String comments { get; set; }

    private Case theCase;

    public AvailabilityFormController() {
        validLink = false;
        alreadyResponded = false;
        submitted = false;
    }

    public PageReference init() {
        Map<String, String> p = ApexPages.currentPage().getParameters();
        String cParam = p.get('c');
        token = p.get('t');
        if (String.isBlank(cParam) || String.isBlank(token)) {
            errorMessage = 'This link is incomplete.';
            return null;
        }
        try { caseId = (Id) cParam; } catch (Exception e) {
            errorMessage = 'This link is not valid.';
            return null;
        }

        List<Case> rows = [
            SELECT Id, Account.Name, Availability_Token__c, Availability_Token_Expiry__c,
                   Availability_Request_Status__c
            FROM Case WHERE Id = :caseId LIMIT 1
        ];
        if (rows.isEmpty() || String.isBlank(rows[0].Availability_Token__c)
                || rows[0].Availability_Token__c != token) {
            errorMessage = 'This link is not valid.';
            return null;
        }
        theCase = rows[0];
        if (theCase.Availability_Token_Expiry__c != null
                && theCase.Availability_Token_Expiry__c < Date.today()) {
            errorMessage = 'This link has expired. Please contact HR.';
            return null;
        }

        validLink = true;
        employeeName = theCase.Account.Name;
        if (theCase.Availability_Request_Status__c == 'Responded') {
            alreadyResponded = true; // show already-submitted message; still allow re-submit
        }
        return null;
    }

    public PageReference submit() {
        if (!validLink || theCase == null) {
            errorMessage = 'This link is not valid.';
            return null;
        }
        if (String.isBlank(availability)) {
            errorMessage = 'Please choose an availability option.';
            return null;
        }
        if (String.isBlank(confirmation)) {
            errorMessage = 'Please choose Yes or No.';
            return null;
        }
        if (availability != 'Available') {
            if (unavailableFrom == null || unavailableTo == null) {
                errorMessage = 'Please provide the unavailable from and to dates.';
                return null;
            }
            if (unavailableTo < unavailableFrom) {
                errorMessage = 'Unavailable To cannot be before Unavailable From.';
                return null;
            }
        } else {
            unavailableFrom = null;
            unavailableTo = null;
        }

        Case c = new Case(
            Id = theCase.Id,
            Availability_Response__c       = availability,
            Availability_Confirmation__c   = confirmation,
            Unavailable_From__c            = unavailableFrom,
            Unavailable_To__c              = unavailableTo,
            Availability_Comments__c       = comments,
            Availability_Responded_Date__c = Datetime.now(),
            Availability_Request_Status__c = 'Responded'
        );
        try {
            update c;
            submitted = true;
            errorMessage = null;
        } catch (Exception e) {
            errorMessage = 'Could not save your response. Please try again or contact HR.';
        }
        return null;
    }
}
