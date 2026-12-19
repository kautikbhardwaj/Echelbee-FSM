<?php
// Patch only the service form fields in the existing WordPress theme template.
if (PHP_SAPI !== 'cli') exit(1);
$templatePath = $argv[1] ?? '';
$fieldsPath = $argv[2] ?? '';
$outputPath = $argv[3] ?? '';
$template = $templatePath !== '' ? file_get_contents($templatePath) : false;
$fields = $fieldsPath !== '' ? file_get_contents($fieldsPath) : false;
if ($template === false || $fields === false || $outputPath === '') exit(2);
$updated = preg_replace_callback(
    '~(<form\b[^>]*\bid=["\']serviceCallForm["\'][^>]*>)[\s\S]*?(<button\b[^>]*\bid=["\']serviceSubmitBtn["\'])~i',
    function ($parts) use ($fields) {
        return $parts[1] . "\n" . $fields . '            ' . $parts[2];
    },
    $template, 1, $replacements
);
if ($updated === null || $replacements !== 1) exit(3);
$script = <<<'JS'
    /* echelbee-registered-machine-select-v2 */
    (() => {
    const machineField = document.getElementById('serviceMachineId');
    const serviceForm = document.getElementById('serviceCallForm');
    const organization = document.getElementById('serviceOrganization');
    const organizationAddress = document.getElementById('serviceAddress');
    const contact = document.getElementById('serviceContact');
    const phone = document.getElementById('servicePhone');
    const make = document.getElementById('serviceMachineMake');
    const model = document.getElementById('serviceModel');
    const serial = document.getElementById('serviceSerial');
    const organizationStatus = document.getElementById('serviceOrganizationLookupStatus');
    const savedSelect = document.getElementById('serviceSavedMachine');
    const savedGroup = document.getElementById('serviceSavedMachineGroup');
    const lookupStatus = document.getElementById('serviceMachineLookupStatus');
    let lookupTimer = null;
    let selectingSavedMachine = false;
    let savedMachines = [];
    if (machineField) machineField.value = new URLSearchParams(window.location.search).get('machine') || '';
    if (serviceForm && organization && organizationAddress && contact && phone && make && model && serial && savedSelect) {
        const digits = value => String(value || '').replace(/\D/g, '');
        const clearSelection = () => {
            if (selectingSavedMachine) return;
            if (machineField) machineField.value = '';
            if (savedSelect.value) savedSelect.value = '';
        };
        [organization, organizationAddress, contact, phone, make, model, serial].forEach(field => field.addEventListener('input', clearSelection));
        const setOptions = (id, values) => {
            const list = document.getElementById(id);
            if (!list) return;
            list.replaceChildren(...[...new Set(values.filter(Boolean))].map(value => {
                const option = document.createElement('option'); option.value = value; return option;
            }));
        };
        const refreshMachineOptions = () => {
            const selectedMake = make.value.trim().toLowerCase();
            const selectedName = model.value.trim().toLowerCase();
            const matching = savedMachines.filter(item =>
                (!selectedMake || String(item.machineMake || '').toLowerCase() === selectedMake) &&
                (!selectedName || String(item.machineName || '').toLowerCase() === selectedName)
            );
            setOptions('serviceMachineNameOptions', savedMachines
                .filter(item => !selectedMake || String(item.machineMake || '').toLowerCase() === selectedMake)
                .map(item => item.machineName));
            setOptions('serviceMachineSerialOptions', matching.map(item => item.serialNumber));
        };
        const lookup = async () => {
            const org = organization.value.trim();
            const person = contact.value.trim();
            const number = digits(phone.value);
            savedSelect.replaceChildren(new Option('Enter a new machine or choose a saved machine', ''));
            savedGroup.hidden = true;
            setOptions('serviceOrganizationOptions', []);
            setOptions('serviceMachineMakeOptions', ['RICOH', 'SHARP']);
            setOptions('serviceMachineNameOptions', []);
            setOptions('serviceMachineSerialOptions', []);
            savedMachines = [];
            window.echelbeeSavedMachines = [];
            if (machineField) machineField.value = '';
            if (person.length < 2 || number.length < 7) {
                if (lookupStatus) lookupStatus.textContent = '';
                if (organizationStatus) organizationStatus.textContent = '';
                return;
            }
            const organizationLookup = org.length < 2;
            if (!organizationLookup && organizationAddress.value.trim().length < 4) {
                savedGroup.hidden = false;
                if (lookupStatus) lookupStatus.textContent = 'Enter the organization address to find its saved machines.';
                return;
            }
            if (organizationLookup) {
                if (organizationStatus) organizationStatus.textContent = 'Finding saved organizations for this contact…';
                if (lookupStatus) lookupStatus.textContent = '';
            } else {
                if (organizationStatus) organizationStatus.textContent = '';
                if (lookupStatus) lookupStatus.textContent = 'Checking saved machines…';
            }
            try {
                const response = await fetch(new URL('/fsm-api/v1/public/service-machine-options', window.location.origin), {
                    method: 'POST', headers: {'Content-Type': 'application/json'},
                    body: JSON.stringify({organizationName: org, organizationAddress: organizationAddress.value.trim(), contactName: person, contactNumber: phone.value})
                });
                if (!response.ok) throw new Error('lookup unavailable');
                const result = await response.json();
                if (organizationLookup) {
                    setOptions('serviceOrganizationOptions', Array.isArray(result.organizations) ? result.organizations : []);
                    if (organizationStatus) organizationStatus.textContent = result.organizations?.length ? 'Saved organizations for this contact are available in the dropdown.' : 'No saved organization matched this contact. Enter the organization name.';
                    return;
                }
                const machines = Array.isArray(result.machines) ? result.machines : [];
                savedMachines = machines;
                window.echelbeeSavedMachines = machines;
                setOptions('serviceOrganizationOptions', result.organization ? [result.organization] : []);
                setOptions('serviceMachineMakeOptions', ['RICOH', 'SHARP', ...machines.map(item => item.machineMake)]);
                refreshMachineOptions();
                machines.forEach(item => savedSelect.add(new Option(
                    [item.machineMake, item.machineName, item.serialNumber ? 'S/N ' + item.serialNumber : ''].filter(Boolean).join(' · '), item.id
                )));
                savedGroup.hidden = false;
                if (lookupStatus) lookupStatus.textContent = machines.length ? 'Saved machines matched to this organization and address.' : 'No saved machine matched. Enter the machine details below; they will be saved with the service call.';
            } catch (_) {
                if (organizationStatus) organizationStatus.textContent = organizationLookup ? 'Organization lookup is unavailable. Enter the organization name.' : '';
                savedGroup.hidden = false;
                if (lookupStatus) lookupStatus.textContent = 'Saved-machine lookup is unavailable. You can enter the machine details below.';
            }
        };
        [organization, organizationAddress, contact, phone].forEach(field => field.addEventListener('input', () => {
            clearTimeout(lookupTimer); lookupTimer = setTimeout(lookup, 450);
        }));
        [make, model].forEach(field => field.addEventListener('input', refreshMachineOptions));
        savedSelect.addEventListener('change', () => {
            const item = (window.echelbeeSavedMachines || []).find(machine => machine.id === savedSelect.value);
            if (!item) { if (machineField) machineField.value = ''; return; }
            selectingSavedMachine = true;
            organization.value = item.organizationName || organization.value;
            make.value = item.machineMake || '';
            model.value = item.machineName || '';
            serial.value = item.serialNumber || '';
            const department = document.getElementById('serviceDepartment'); if (department && item.department) department.value = item.department;
            const address = document.getElementById('serviceAddress'); if (address && item.address) address.value = item.address;
            const location = document.getElementById('serviceLocation'); if (location && item.location) location.value = item.location;
            if (machineField) machineField.value = item.id;
            selectingSavedMachine = false;
        });
    }
    })();
JS;
if (strpos($updated, 'echelbee-registered-machine-select-v2') === false) {
    $needle = "handleForm('serviceCallForm',";
    $offset = strpos($updated, $needle);
    if ($offset === false) exit(4);
    $updated = substr_replace($updated, $script . "\n    ", $offset, 0);
}
exit(file_put_contents($outputPath, $updated) === false ? 5 : 0);
