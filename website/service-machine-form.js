(() => {
  const form = document.getElementById('serviceCallForm');
  if (!form || form.dataset.machineOptionsReadyV2 === '1') return;
  const field = id => document.getElementById(id);
  const organization = field('serviceOrganization');
  const contact = field('serviceContact');
  const phone = field('servicePhone');
  const address = field('serviceAddress');
  const model = field('serviceModel');
  const serial = field('serviceSerial');
  if (!organization || !contact || !phone || !address || !model || !serial) return;
  form.dataset.machineOptionsReadyV2 = '1';

  const groupFor = element => element.closest('.form-group') || element.parentElement;
  const makeList = field('serviceMachineMakeOptions') || document.createElement('datalist');
  makeList.id = 'serviceMachineMakeOptions';
  if (!makeList.isConnected) document.body.append(makeList);
  const make = field('serviceMachineMake') || document.createElement('input');
  if (!make.id) {
    const wrapper = document.createElement('div'); wrapper.className = 'form-group';
    const label = document.createElement('label'); label.htmlFor = 'serviceMachineMake'; label.textContent = 'Machine Make *';
    make.id = 'serviceMachineMake'; make.name = 'machineMake'; make.type = 'text'; make.maxLength = 100;
    wrapper.append(label, make); groupFor(model).before(wrapper);
  }
  make.required = true; make.setAttribute('list', makeList.id); make.autocomplete = 'off';
  const hiddenMachine = field('serviceMachineId') || document.createElement('input');
  if (!hiddenMachine.id) {
    hiddenMachine.type = 'hidden'; hiddenMachine.id = 'serviceMachineId'; hiddenMachine.name = 'machineId'; form.append(hiddenMachine);
  }
  const ensureList = (id, input) => {
    let list = field(id);
    if (!list) { list = document.createElement('datalist'); list.id = id; document.body.append(list); }
    input.setAttribute('list', id); input.autocomplete = 'off'; return list;
  };
  const organizationList = ensureList('serviceOrganizationOptions', organization);
  let organizationStatus = field('serviceOrganizationLookupStatus');
  if (!organizationStatus) {
    organizationStatus = document.createElement('small'); organizationStatus.id = 'serviceOrganizationLookupStatus';
    organizationStatus.setAttribute('aria-live', 'polite'); groupFor(organization).append(organizationStatus);
  }
  const modelList = ensureList('serviceMachineNameOptions', model);
  const serialList = ensureList('serviceMachineSerialOptions', serial);
  const savedGroup = field('serviceSavedMachineGroup') || document.createElement('div');
  if (!savedGroup.id) {
    savedGroup.id = 'serviceSavedMachineGroup'; savedGroup.className = 'form-group';
    const label = document.createElement('label'); label.htmlFor = 'serviceSavedMachine'; label.textContent = 'Saved machine at this organization (optional)';
    const select = document.createElement('select'); select.id = 'serviceSavedMachine';
    select.append(new Option('Enter a new machine or choose a saved machine', ''));
    const status = document.createElement('small'); status.id = 'serviceMachineLookupStatus'; status.setAttribute('aria-live', 'polite');
    savedGroup.append(label, select, status); groupFor(make).before(savedGroup);
  }
  const select = field('serviceSavedMachine');
  const status = field('serviceMachineLookupStatus');
  if (!select || !status) return;

  let machines = [];
  let timer = null;
  let selecting = false;
  const cleanName = value => String(value || '').trim().replace(/\s+/g, ' ').toLowerCase();
  const digits = value => String(value || '').replace(/\D/g, '');
  const setList = (list, values) => {
    list.replaceChildren(...[...new Set(values.filter(Boolean))].map(value => new Option('', value)));
  };
  const refreshMachineLists = () => {
    const selectedMake = cleanName(make.value);
    const selectedModel = cleanName(model.value);
    const filtered = machines.filter(item =>
      (!selectedMake || cleanName(item.machineMake) === selectedMake) &&
      (!selectedModel || cleanName(item.machineName) === selectedModel));
    setList(modelList, machines.filter(item => !selectedMake || cleanName(item.machineMake) === selectedMake).map(item => item.machineName));
    setList(serialList, filtered.map(item => item.serialNumber));
  };
  const clearLink = () => {
    if (!selecting) hiddenMachine.value = '';
    if (!selecting && select.value) select.value = '';
  };
  [organization, address, contact, phone, make, model, serial].forEach(input => input.addEventListener('input', clearLink));
  [make, model].forEach(input => input.addEventListener('input', refreshMachineLists));
  const lookup = async () => {
    const org = organization.value.trim();
    const person = contact.value.trim();
    const number = digits(phone.value);
    machines = []; hiddenMachine.value = '';
    select.replaceChildren(new Option('Enter a new machine or choose a saved machine', ''));
    setList(organizationList, []); setList(makeList, ['RICOH', 'SHARP']);
    setList(modelList, []); setList(serialList, []);
    if (person.length < 2 || number.length < 7) { savedGroup.hidden = true; status.textContent = ''; organizationStatus.textContent = ''; return; }
    const organizationLookup = org.length < 2;
    if (!organizationLookup && address.value.trim().length < 4) {
      savedGroup.hidden = false; status.textContent = 'Enter the organization address to find its saved machines.'; return;
    }
    savedGroup.hidden = organizationLookup;
    status.textContent = organizationLookup ? '' : 'Checking saved machines…';
    organizationStatus.textContent = organizationLookup ? 'Finding saved organizations for this contact…' : '';
    try {
      const response = await fetch(new URL('/fsm-api/v1/public/service-machine-options', location.origin), {
        method: 'POST', headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({organizationName: org, organizationAddress: address.value.trim(), contactName: person, contactNumber: phone.value})
      });
      if (!response.ok) throw new Error('lookup unavailable');
      const result = await response.json();
      if (organizationLookup) {
        setList(organizationList, Array.isArray(result.organizations) ? result.organizations : []);
        organizationStatus.textContent = result.organizations?.length
          ? 'Saved organizations for this contact are available in the dropdown.'
          : 'No saved organization matched this contact. Enter the organization name.';
        return;
      }
      organizationStatus.textContent = '';
      machines = Array.isArray(result.machines) ? result.machines : [];
      setList(organizationList, result.organization ? [result.organization] : []);
      setList(makeList, ['RICOH', 'SHARP', ...machines.map(item => item.machineMake)]);
      refreshMachineLists();
      machines.forEach(item => select.add(new Option(
        [item.machineMake, item.machineName, item.serialNumber ? 'S/N ' + item.serialNumber : ''].filter(Boolean).join(' · '), item.id)));
      status.textContent = machines.length
        ? 'Saved machines matched to this organization and address.'
        : 'No saved machine matched. Enter the make below; it will be saved with the service call.';
    } catch (_) {
      organizationStatus.textContent = organizationLookup ? 'Organization lookup is unavailable. Enter the organization name.' : '';
      status.textContent = 'Saved-machine lookup is unavailable. Enter the machine details below.';
    }
  };
  [organization, address, contact, phone].forEach(input => input.addEventListener('input', () => {
    clearTimeout(timer); timer = setTimeout(lookup, 450);
  }));
  select.addEventListener('change', () => {
    const item = machines.find(record => record.id === select.value);
    if (!item) { hiddenMachine.value = ''; return; }
    selecting = true;
    organization.value = item.organizationName || organization.value;
    make.value = item.machineMake || ''; model.value = item.machineName || ''; serial.value = item.serialNumber || '';
    const department = field('serviceDepartment'); if (department && item.department) department.value = item.department;
    const address = field('serviceAddress'); if (address && item.address) address.value = item.address;
    const locationField = field('serviceLocation'); if (locationField && item.location) locationField.value = item.location;
    hiddenMachine.value = item.id;
    selecting = false;
  });
  const linkedId = new URLSearchParams(location.search).get('machine');
  if (linkedId) hiddenMachine.value = linkedId;
})();
