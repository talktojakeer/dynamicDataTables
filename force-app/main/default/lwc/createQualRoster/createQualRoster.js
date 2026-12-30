import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent }               from 'lightning/platformShowToastEvent';
import { getRecord, getFieldValue }     from 'lightning/uiRecordApi';
import USER_ID                          from '@salesforce/user/Id';
import NAME_FIELD                       from '@salesforce/schema/User.Name';
import TITLE_FIELD                      from '@salesforce/schema/User.Title';
import searchRecruitClassAndContacts    from '@salesforce/apex/QualRosterController.searchRecruitClassAndContacts';
import searchUsers                      from '@salesforce/apex/QualRosterController.searchUsers';
import getContactMembers                from '@salesforce/apex/QualRosterController.getContactMembers';
import addToRoster                      from '@salesforce/apex/QualRosterController.addToRoster';
import checkRosterLabelExists           from '@salesforce/apex/QualRosterController.checkRosterLabelExists';
import DPS_BADGE                        from '@salesforce/resourceUrl/FaqpDpsLogo';
import { getObjectInfo, getPicklistValues } from 'lightning/uiObjectInfoApi';
import WEAPON_OBJECT      from '@salesforce/schema/FIR_Weapon_Qualification_Detail__c';
import WEAPON_TYPE_FIELD  from '@salesforce/schema/FIR_Weapon_Qualification_Detail__c.Weapon_Type__c';
import SIGHT_FIELD        from '@salesforce/schema/FIR_Weapon_Qualification_Detail__c.Sight_Type__c';
import MANUFACTURER_FIELD from '@salesforce/schema/FIR_Weapon_Qualification_Detail__c.Manufacturer__c';
import MODEL_FIELD        from '@salesforce/schema/FIR_Weapon_Qualification_Detail__c.Model__c';

export default class CreateQualRoster extends LightningElement {

    _selectedData = [];
    _rcRaw        = [];
    _conRaw       = [];
    dpsBadgeUrl   = DPS_BADGE;

    _manuallyRemovedIds = new Set();

    @track lookupSearchKey    = '';
    @track showLookupDropdown = false;
    @track isLookupSearching  = false;
    // Wait this long after the user stops typing before calling Apex (ms).
    searchDebounceMs = 1000;

    @track _rcResults  = [];
    @track _conResults = [];

    lookupSearchTimeout;

    get hasSelections()        { return this._selectedData.length > 0; }
    get hasRcResults()         { return this._rcResults.length > 0; }
    get hasContactResults()    { return this._conResults.length > 0; }
    get hasAnyResults()        { return this.hasRcResults || this.hasContactResults; }
    get rcSearchResults()      { return this._rcResults; }
    get contactSearchResults() { return this._conResults; }

    // ═══════════════════════════════════════════════════════════════════════
    // Two separate row arrays
    // ═══════════════════════════════════════════════════════════════════════
    @track rcRowData  = [];   // Recruit class members
    @track indRowData = [];   // Individual person account members

    @track rcTableSearchKey  = '';
    @track indTableSearchKey = '';

    // ── Recruit class table getters ──
    get hasRcSelection()   { return this._selectedData.some(i => i.type === 'rc'); }
    get selectedRcName()   { const rc = this._selectedData.find(i => i.type === 'rc'); return rc ? rc.name : ''; }
    get rcMemberCount()    { return this.rcRowData.length; }
    get hasRcCheckedRows() { return this.rcRowData.some(r => r.selected); }
    get allRcRowsChecked() { return this.rcRowData.length > 0 && this.rcRowData.every(r => r.selected); }

    get filteredRcRows() {
        if (!this.rcTableSearchKey || !this.rcTableSearchKey.trim()) return this.rcRowData;
        const key = this.rcTableSearchKey.toLowerCase();
        return this.rcRowData.filter(r =>
            (r.contactName && r.contactName.toLowerCase().includes(key)) ||
            (r.tins != null && String(r.tins).toLowerCase().includes(key)) ||
            (r.division    && r.division.toLowerCase().includes(key))
        );
    }

    // ── Individual table getters ──
    get hasIndividualRows()  { return this.indRowData.length > 0; }
    get individualMemberCount() { return this.indRowData.length; }
    get hasIndCheckedRows()  { return this.indRowData.some(r => r.selected); }
    get allIndRowsChecked()  { return this.indRowData.length > 0 && this.indRowData.every(r => r.selected); }

    get filteredIndRows() {
        if (!this.indTableSearchKey || !this.indTableSearchKey.trim()) return this.indRowData;
        const key = this.indTableSearchKey.toLowerCase();
        return this.indRowData.filter(r =>
            (r.contactName && r.contactName.toLowerCase().includes(key)) ||
            (r.tins != null && String(r.tins).toLowerCase().includes(key)) ||
            (r.division    && r.division.toLowerCase().includes(key))
        );
    }

    // ── Combined getters ──
    get hasCheckedRows()    { return this.hasRcCheckedRows || this.hasIndCheckedRows; }
    get hasTotalRows()      { return this.rcRowData.length > 0 || this.indRowData.length > 0; }
    get totalMemberCount()  { return this.rcRowData.length + this.indRowData.length; }
    get isAddDisabled()     { return !this.testDate || !this.location || !this.lightningCondition || !this.selectedInstructor; }

    _refreshDropdownState() {
        const selectedIds = new Set(this._selectedData.map(i => i.id));

        // Collect IDs of members already in the RC table so they don't appear in search
        const rcContactIds  = new Set(this.rcRowData.map(r => r.contactId).filter(Boolean));
        const rcAccountIds  = new Set(this.rcRowData.map(r => r.personAccountId).filter(Boolean));

        this._rcResults  = this._rcRaw.map(r => ({
            Id: r.Id, Name: r.Name,
            alreadySelected: selectedIds.has(r.Id),
            itemClass: selectedIds.has(r.Id) ? 'lookup-item lookup-item-selected' : 'lookup-item'
        }));
        this._conResults = this._conRaw
            .filter(c => !rcAccountIds.has(c.Id) && !rcContactIds.has(c.personContactId))
            .map(c => ({
                Id: c.Id, Name: c.Name, tins: c.tins,
                alreadySelected: selectedIds.has(c.Id),
                itemClass: selectedIds.has(c.Id) ? 'lookup-item lookup-item-selected' : 'lookup-item'
            }));
    }

    // ── Instructor Lookup ──────────────────────────────────────────────────
    @track selectedInstructor     = null;
    @track instructorSearchKey    = '';
    @track showInstructorDropdown = false;
    @track isInstructorSearching  = false;
    @track instructorResults      = [];
    instructorSearchTimeout;

    currentUserId = USER_ID;

    @wire(getRecord, { recordId: '$currentUserId', fields: [NAME_FIELD, TITLE_FIELD] })
    wiredCurrentUser({ data, error }) {
        if (data) {
            this.selectedInstructor = { Id: this.currentUserId, Name: getFieldValue(data, NAME_FIELD) };
        } else if (error) {
            this.showErrorToast('Failed to load current user.');
        }
    }

    handleInstructorSearch(event) {
        this.instructorSearchKey = event.target.value;
        clearTimeout(this.instructorSearchTimeout);
        const key = (this.instructorSearchKey || '').trim();
        if (key.length < 1) {
            this.isInstructorSearching  = false;
            this.showInstructorDropdown = false;
            this.instructorResults      = [];
            return;
        }
        this.showInstructorDropdown = true;
        const searchFor = key;
        this.instructorSearchTimeout = setTimeout(() => {
            this.isInstructorSearching = true;
            searchUsers({ searchKey: searchFor })
                .then(result => {
                    this.isInstructorSearching = false;
                    if ((this.instructorSearchKey || '').trim() !== searchFor) return;
                    this.instructorResults = result || [];
                })
                .catch(error => { this.isInstructorSearching = false; this.showErrorToast('Instructor search failed: ' + this.reduceErrors(error)); });
        }, this.searchDebounceMs);
    }

    handleInstructorFocus() {
        if (this.instructorSearchKey && this.instructorSearchKey.trim().length >= 1) this.showInstructorDropdown = true;
    }

    handleInstructorSelect(event) {
        this.selectedInstructor     = { Id: event.currentTarget.dataset.id, Name: event.currentTarget.dataset.name };
        this.instructorSearchKey    = '';
        this.showInstructorDropdown = false;
        this.instructorResults      = [];
    }

    handleClearInstructor() { this.selectedInstructor = null; this.instructorSearchKey = ''; }

    // ── Session fields ─────────────────────────────────────────────────────
    @track testDate           = '';
    @track location           = '';
    @track lightningCondition = '';
    @track isLoadingMembers   = false;

    // ═══════════════════════════════════════════════════════════════════════
    // MASS APPLY
    // ═══════════════════════════════════════════════════════════════════════
    @track massWeaponType   = '';
    @track massManufacturer = '';
    @track massModel        = '';
    @track massSightType    = '';

    // ── Dynamic picklists (fetched from Salesforce, dependency-aware) ──────
    @wire(getObjectInfo, { objectApiName: WEAPON_OBJECT })
    weaponObjectInfo;
    get _rtId() { return this.weaponObjectInfo && this.weaponObjectInfo.data
        ? this.weaponObjectInfo.data.defaultRecordTypeId : undefined; }

    @wire(getPicklistValues, { recordTypeId: '$_rtId', fieldApiName: WEAPON_TYPE_FIELD })
    weaponTypePicklist;
    @wire(getPicklistValues, { recordTypeId: '$_rtId', fieldApiName: SIGHT_FIELD })
    sightPicklist;
    @wire(getPicklistValues, { recordTypeId: '$_rtId', fieldApiName: MANUFACTURER_FIELD })
    manufacturerPicklist;
    @wire(getPicklistValues, { recordTypeId: '$_rtId', fieldApiName: MODEL_FIELD })
    modelPicklist;

    _dependentOptions(picklist, controllingValue) {
        if (!picklist || !picklist.data || !controllingValue) return [];
        const key = picklist.data.controllerValues[controllingValue];
        if (key === undefined) return [];
        return picklist.data.values
            .filter(o => o.validFor.includes(key))
            .map(o => ({ label: o.label, value: o.value }));
    }

    get weaponTypeOptions() {
        const vals = (this.weaponTypePicklist && this.weaponTypePicklist.data)
            ? this.weaponTypePicklist.data.values : [];
        return vals.map(o => ({ label: o.label, value: o.value }));
    }
    get isOtherWeaponType()        { return this.massWeaponType === 'Other'; }
    get massManufacturerOptions()  { return !this.massWeaponType || this.isOtherWeaponType ? [] : this._dependentOptions(this.manufacturerPicklist, this.massWeaponType); }
    get isMassManufacturerDisabled() { return !this.massWeaponType || this.isOtherWeaponType; }
    get massModelOptions()         { return !this.massManufacturer ? [] : this._dependentOptions(this.modelPicklist, this.massManufacturer); }
    get isMassModelDisabled()      { return !this.massManufacturer || this.isOtherWeaponType; }
    get massSightTypeOptions()     { return !this.massWeaponType || this.isOtherWeaponType ? [] : this._dependentOptions(this.sightPicklist, this.massWeaponType); }
    get isMassSightTypeDisabled()  { return !this.massWeaponType || this.isOtherWeaponType; }
    get isMassApplyDisabled()      { return !this.massWeaponType || !this.hasCheckedRows; }

    handleMassWeaponTypeChange(event) {
        this.massWeaponType   = event.target.value;
        this.massManufacturer = '';
        this.massModel        = '';
        this.massSightType    = '';
        setTimeout(() => {
            const sightEl = this.template.querySelector('select[data-mass="sight"]');
            if (sightEl) sightEl.value = '';
        }, 0);
    }
    handleMassManufacturerChange(event) { this.massManufacturer = event.target.value; this.massModel = ''; }
    handleMassModelChange(event)        { this.massModel = event.target.value; }
    handleMassSightTypeChange(event)    { this.massSightType = event.target.value; }
    handleMassClear()                   { this.massWeaponType = ''; this.massManufacturer = ''; this.massModel = ''; this.massSightType = ''; }

    handleMassApply() {
        if (!this.massWeaponType) { this.showErrorToast('Please select at least a Weapon Type before applying.'); return; }

        const totalChecked = [...this.rcRowData, ...this.indRowData].filter(r => r.selected).length;
        if (totalChecked === 0) { this.showErrorToast('Please select one or more rows to apply weapon details.'); return; }

        const newEntry = {
            weaponType   : this.massWeaponType,
            manufacturer : this.massManufacturer || '',
            model        : this.massModel        || '',
            sightType    : this.massSightType     || ''
        };

        const applyToRows = (rows) => rows.map(r => {
            if (!r.selected) return r;
            const entries = [...(r.weaponEntries || [])];
            const isDuplicate = entries.some(e =>
                e.weaponType === newEntry.weaponType && e.manufacturer === newEntry.manufacturer &&
                e.model === newEntry.model && e.sightType === newEntry.sightType
            );
            if (!isDuplicate) entries.push(newEntry);
            // Unselect the row after applying
            return this._computeWeaponDisplay({ ...r, weaponEntries: entries, selected: false, rowClass: this._rowClassFor(r, false) });
        });

        this.rcRowData  = applyToRows(this.rcRowData);
        this.indRowData = applyToRows(this.indRowData);

        // Auto-clear weapon picklists after apply
        this.massWeaponType   = '';
        this.massManufacturer = '';
        this.massModel        = '';
        this.massSightType    = '';

        // Force-reset native select elements
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => {
            const massCard = this.template.querySelector('.mass-apply-card');
            if (massCard) {
                massCard.querySelectorAll('select.field-input').forEach(el => { el.value = ''; });
            }
        }, 0);

        this.dispatchEvent(new ShowToastEvent({ title: 'Applied', message: `Weapon details applied to ${totalChecked} member(s).`, variant: 'success', mode: 'dismissable' }));
    }

    // ── Roster Label Modal ─────────────────────────────────────────────────
    @track showRosterLabelModal = false;
    @track rosterLabel          = '';
    @track rosterLabelError     = '';
    @track isSavingRoster       = false;

    _pendingRosterPayload = null;
    _pendingFirstRc       = null;

    get rosterLabelInputClass() { return this.rosterLabelError ? 'modal-input modal-input-error' : 'modal-input'; }

    handleRosterLabelInput(event) { this.rosterLabel = event.target.value; this.rosterLabelError = ''; }
    handleModalBackdropClick()    { this.handleRosterLabelCancel(); }

    handleRosterLabelCancel() {
        this.showRosterLabelModal = false; this.rosterLabel = ''; this.rosterLabelError = '';
        this.isSavingRoster = false; this._pendingRosterPayload = null; this._pendingFirstRc = null;
    }

    handleRosterLabelConfirm() {
        const label = (this.rosterLabel || '').trim();
        if (!label) { this.rosterLabelError = 'Roster Label is required.'; return; }
        this.isSavingRoster = true; this.rosterLabelError = '';
        checkRosterLabelExists({ rosterLabel: label })
            .then(isDuplicate => {
                if (isDuplicate) { this.rosterLabelError = 'Roster Label already exists. Please choose a different label.'; this.isSavingRoster = false; }
                else { this._submitRoster(label); }
            })
            .catch(error => { this.isSavingRoster = false; this.rosterLabelError = 'Unable to validate label: ' + this.reduceErrors(error); });
    }

    // ── Lookup handlers ────────────────────────────────────────────────────
    handleLookupFocus() {
        if (this.lookupSearchKey && this.lookupSearchKey.trim().length >= 1) this.showLookupDropdown = true;
    }

    handleLookupSearch(event) {
        this.lookupSearchKey = event.target.value;
        clearTimeout(this.lookupSearchTimeout);

        const key = (this.lookupSearchKey || '').trim();
        if (key.length < 1) {
            // Cleared/empty: stop the spinner and reset results (fixes the
            // spinner that kept spinning after erasing the search text).
            this.isLookupSearching = false;
            this.showLookupDropdown = false;
            this._rcRaw = []; this._conRaw = []; this._rcResults = []; this._conResults = [];
            return;
        }

        this.showLookupDropdown = true;
        const searchFor = key; // capture for this debounce cycle (stale-guard)

        // Wait until the user pauses typing before calling Apex.
        this.lookupSearchTimeout = setTimeout(() => {
            this.isLookupSearching = true; // spinner only while the server call runs
            searchRecruitClassAndContacts({ searchKey: searchFor })
                .then(result => {
                    this.isLookupSearching = false;
                    // Ignore a stale response if the box changed since this fired.
                    if ((this.lookupSearchKey || '').trim() !== searchFor) return;
                    this._rcRaw = result.recruitClasses || [];
                    const seen  = new Set();
                    this._conRaw = (result.contacts || [])
                        .filter(c => { const k = (c.Name || '').toLowerCase().trim(); 
                            if (seen.has(k)) return false; 
                            seen.add(k); return true; })
                        .map(c => ({ Id: c.Id, Name: c.Name, tins: c.TINS, personContactId: c.PersonContactId }));
                    this._refreshDropdownState();
                })
                .catch(error => { this.isLookupSearching = false; this.showErrorToast('Search failed: ' + this.reduceErrors(error)); });
        }, this.searchDebounceMs);
    }

    handleLookupSelect(event) {
        const id   = event.currentTarget.dataset.id;
        const name = event.currentTarget.dataset.name;
        const type = event.currentTarget.dataset.type;
        const tins = event.currentTarget.dataset.tins || '';
        if (!id) return;

        const existingIdx = this._selectedData.findIndex(i => i.id === id);
        if (existingIdx >= 0) {
            this._selectedData = [...this._selectedData.slice(0, existingIdx), ...this._selectedData.slice(existingIdx + 1)];
        } else {
            if (type === 'contact') {
                const raw = this._conRaw.find(c => c.Id === id);
                const shadowContactId = raw ? raw.personContactId : null;
                if (shadowContactId && this._manuallyRemovedIds.has(shadowContactId)) this._manuallyRemovedIds.delete(shadowContactId);
                if (this._manuallyRemovedIds.has(id)) this._manuallyRemovedIds.delete(id);
            }
            if (type === 'rc') {
                this._selectedData = this._selectedData.filter(i => i.type !== 'rc');
                this._manuallyRemovedIds = new Set();
            }
            this._selectedData = [...this._selectedData, { id, name, type, tins }];
        }

        this.lookupSearchKey = ''; this.showLookupDropdown = false;
        this._rcRaw = []; this._conRaw = []; this._rcResults = []; this._conResults = [];
        this._reloadAllMembers();
    }

    // ── Reload members into separate arrays ────────────────────────────────
    _reloadAllMembers() {
        if (this._selectedData.length === 0) { this.rcRowData = []; this.indRowData = []; return; }

        // Snapshot weapon data
        const snapshot = {};
        [...this.rcRowData, ...this.indRowData].forEach(r => {
            if (r.contactId) {
                snapshot[r.contactId] = { weaponEntries: r.weaponEntries || [], selected: r.selected || false, personAccountId: r.personAccountId || null };
            }
        });

        this.isLoadingMembers = true;

        const rcItems      = this._selectedData.filter(i => i.type === 'rc');
        const contactItems = this._selectedData.filter(i => i.type === 'contact');

        // Load recruit class members
        const rcPromises = rcItems.map(item =>
            getContactMembers({ recruitClassId: item.id, contactId: null }).then(r => r || []).catch(() => [])
        );

        // Load individual contacts
        const conPromises = contactItems.map(item =>
            getContactMembers({ recruitClassId: null, contactId: item.id }).then(r => r || []).catch(() => [])
        );

        Promise.all([Promise.all(rcPromises), Promise.all(conPromises)])
            .then(([rcResults, conResults]) => {
                // Build RC rows
                const rcSeen = new Set();
                const rcRows = [];
                rcResults.forEach(list => {
                    (list || []).forEach(row => {
                        if (row.contactId && this._manuallyRemovedIds.has(row.contactId)) return;
                        if (row.personAccountId && this._manuallyRemovedIds.has(row.personAccountId)) return;
                        if (row.contactId && rcSeen.has(row.contactId)) return;
                        if (row.contactId) rcSeen.add(row.contactId);
                        rcRows.push(row);
                    });
                });
                rcRows.sort((a, b) => (a.contactName || '').localeCompare(b.contactName || ''));

                // Build individual rows (exclude anyone already in RC table)
                const indRows = [];
                conResults.forEach(list => {
                    (list || []).forEach(row => {
                        if (row.contactId && this._manuallyRemovedIds.has(row.contactId)) return;
                        if (row.personAccountId && this._manuallyRemovedIds.has(row.personAccountId)) return;
                        if (row.contactId && rcSeen.has(row.contactId)) return; // skip if already in RC
                        indRows.push(row);
                    });
                });
                indRows.sort((a, b) => (a.contactName || '').localeCompare(b.contactName || ''));

                // Build rows with snapshot restore
                this.rcRowData = rcRows.map(row => {
                    const built = this.buildRow(row);
                    const snap  = snapshot[built.contactId];
                    if (snap) { built.weaponEntries = snap.weaponEntries; built.selected = snap.selected; }
                    return this._computeWeaponDisplay(built);
                });

                this.indRowData = indRows.map(row => {
                    const built = this.buildRow(row);
                    const snap  = snapshot[built.contactId];
                    if (snap) { built.weaponEntries = snap.weaponEntries; built.selected = snap.selected; }
                    return this._computeWeaponDisplay(built);
                });

                this.isLoadingMembers = false;
            })
            .catch(error => { this.isLoadingMembers = false; this.showErrorToast('Failed to load members: ' + this.reduceErrors(error)); });
    }

    buildRow(row) {
        const recordLink = row.personAccountId
            ? `/lightning/r/Account/${row.personAccountId}/view`
            : (row.contactId ? `/lightning/r/Contact/${row.contactId}/view` : '#');
        const isInstructor = row.isFirearmsInstructor === true;
        return {
            memberId: row.memberId || null, contactId: row.contactId || null,
            personAccountId: row.personAccountId || null, contactName: row.contactName || '',
            contactUrl: recordLink, tins: row.tins || '', division: row.division || '',
            region: row.region || '', selected: false, weaponEntries: [],
            isFirearmsInstructor: isInstructor,
            weaponType: '', manufacturer: '', model: '', sightType: '',
            rowClass: isInstructor ? 'member-row instructor-row' : 'member-row'
        };
    }

    _computeWeaponDisplay(row) {
        const entries = row.weaponEntries || [];
        const uniq = (arr) => [...new Set(arr.filter(Boolean))];
        return {
            ...row,
            weaponType   : uniq(entries.map(e => e.weaponType)).join(', '),
            manufacturer : uniq(entries.map(e => e.manufacturer)).join(', '),
            model        : uniq(entries.map(e => e.model)).join(', '),
            sightType    : uniq(entries.map(e => e.sightType)).join(', ')
        };
    }

    // ── Table interaction ──────────────────────────────────────────────────
    handleTestDateChange(event)  { this.testDate           = event.target.value; }
    handleLocationChange(event)  { this.location           = event.target.value; }
    handleLightningChange(event) { this.lightningCondition = event.target.value; }
    handleRcTableSearch(event)   { this.rcTableSearchKey   = event.target.value; }
    handleIndTableSearch(event)  { this.indTableSearchKey  = event.target.value; }

    // ── Select all per table ──
    _rowClassFor(r, selected) {
        const base = r.isFirearmsInstructor ? 'member-row instructor-row' : 'member-row';
        return selected ? base + ' row-selected' : base;
    }

    handleSelectAllRcRows(event) {
        const checked = event.target.checked;
        this.rcRowData = this.rcRowData.map(r => ({ ...r, selected: checked, rowClass: this._rowClassFor(r, checked) }));
    }

    handleSelectAllIndRows(event) {
        const checked = event.target.checked;
        this.indRowData = this.indRowData.map(r => ({ ...r, selected: checked, rowClass: this._rowClassFor(r, checked) }));
    }

    // ── Row check — routes by data-source attribute ──
    handleRowCheck(event) {
        const contactId = event.target.dataset.contactId;
        const source    = event.target.dataset.source;
        const checked   = event.target.checked;

        const updater = (r) => r.contactId === contactId
            ? { ...r, selected: checked, rowClass: this._rowClassFor(r, checked) }
            : r;

        if (source === 'rc') {
            this.rcRowData = this.rcRowData.map(updater);
        } else {
            this.indRowData = this.indRowData.map(updater);
        }
    }

    // ── Remove selected per table ──
    handleRemoveSelectedRc() {
        const toRemove = this.rcRowData.filter(r => r.selected);
        toRemove.forEach(r => {
            if (r.contactId) this._manuallyRemovedIds.add(r.contactId);
            if (r.personAccountId) this._manuallyRemovedIds.add(r.personAccountId);
        });
        this.rcRowData = this.rcRowData.filter(r => !r.selected);

        // If all RC members removed, remove the RC selection tag too
        if (this.rcRowData.length === 0) {
            this._selectedData = this._selectedData.filter(i => i.type !== 'rc');

        }
    }

    handleRemoveSelectedInd() {
        const toRemove = this.indRowData.filter(r => r.selected);
        toRemove.forEach(r => {
            if (r.contactId) this._manuallyRemovedIds.add(r.contactId);
            if (r.personAccountId) this._manuallyRemovedIds.add(r.personAccountId);
        });
        // Also remove the contact tags from selections
        const removedAccountIds = new Set(toRemove.map(r => r.personAccountId).filter(Boolean));
        const removedContactIds = new Set(toRemove.map(r => r.contactId).filter(Boolean));
        this._selectedData = this._selectedData.filter(i => {
            if (i.type !== 'contact') return true;
            return !removedAccountIds.has(i.id) && !removedContactIds.has(i.id);
        });

        this.indRowData = this.indRowData.filter(r => !r.selected);
    }

    // ── Add To Roster (combines both tables) ───────────────────────────────
    handleAddToRoster() {
        if (!this.testDate) { this.showErrorToast('Please select a Test Date before adding to roster.'); return; }

        const allRows = [...this.rcRowData, ...this.indRowData];
        const noWeapon = allRows.filter(r => !r.weaponEntries || r.weaponEntries.length === 0);
        if (noWeapon.length > 0) {
            const names = noWeapon.slice(0, 3).map(r => r.contactName).join(', ');
            const extra = noWeapon.length > 3 ? ` and ${noWeapon.length - 3} more` : '';
            this.showErrorToast(`Please assign a weapon type for: ${names}${extra}`);
            return;
        }

        this._pendingRosterPayload = allRows.map(r => ({
            memberId: r.memberId || null, contactId: r.contactId || null,
            contactName: r.contactName, lightningCondition: this.lightningCondition,
            weaponEntries: (r.weaponEntries || []).map(e => ({
                weaponType: e.weaponType || '', manufacturer: e.manufacturer || '',
                model: e.model || '', sightType: e.sightType || ''
            }))
        }));
        this._pendingFirstRc = this._selectedData.find(i => i.type === 'rc') || null;

        this.rosterLabel      = '';
        this.rosterLabelError = ''; this.isSavingRoster = false; this.showRosterLabelModal = true;
    }

    _submitRoster(rosterLabel) {
        this.isSavingRoster = true;
        addToRoster({
            rosterPayload : JSON.stringify(this._pendingRosterPayload),
            recruitClassId: this._pendingFirstRc ? this._pendingFirstRc.id : null,
            testDate      : this.testDate,
            instructorId  : this.selectedInstructor ? this.selectedInstructor.Id : null,
            location      : this.location,
            rosterLabel   : rosterLabel
        })
        .then(count => {
            this.showRosterLabelModal = false; this.isSavingRoster = false;
            this._pendingRosterPayload = null; this._pendingFirstRc = null; this.rosterLabel = '';

            // Full LWC reset
            this._selectedData       = [];
            this._manuallyRemovedIds = new Set();

            this.rcRowData           = [];
            this.indRowData          = [];
            this.rcTableSearchKey    = '';
            this.indTableSearchKey   = '';
            this.testDate            = '';
            this.location            = '';
            this.lightningCondition  = '';
            this.massWeaponType      = '';
            this.massManufacturer    = '';
            this.massModel           = '';
            this.massSightType       = '';

            // Force-reset native select/date elements that don't bind reactively
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            setTimeout(() => {
                this.template.querySelectorAll('select.field-input').forEach(el => { el.value = ''; });
                this.template.querySelectorAll('input[type="date"]').forEach(el => { el.value = ''; });
            }, 0);

            this.dispatchEvent(new ShowToastEvent({ title: 'Roster Saved', message: `${count} FIR Qualification Form(s) created successfully.`, variant: 'success', mode: 'dismissable' }));
        })
        .catch(error => { this.isSavingRoster = false; this.showErrorToast('Save failed: ' + this.reduceErrors(error)); });
    }

    // ── Utilities ──────────────────────────────────────────────────────────
    showErrorToast(msg) {
        this.dispatchEvent(new ShowToastEvent({ title: 'Error', message: msg, variant: 'error', mode: 'dismissable' }));
    }

    reduceErrors(error) {
        if (typeof error === 'string') return error;
        if (error?.body?.message) return error.body.message;
        if (error?.message) return error.message;
        if (Array.isArray(error?.body)) return error.body.map(e => e.message).join(', ');
        return JSON.stringify(error);
    }
}