import { buildProfile, makeIdentifiers, parsePort, policyFields, readCredentials, transports } from './config.js';
import { startDiagram } from './diagram.js';

const $ = (id) => document.getElementById(id);
const domainInput = $('domain');
const keyInput = $('key');
const output = $('output');
const serverCommand = $('server-command');
const policySwitch = $('policy-enabled');
const transportInputs = new Map();
const sliders = new Map();
let lastCredentials;
let identifiers;

for (const [id, { label, port, family }] of Object.entries(transports)) {
  const row = document.createElement('div');
  row.className = 'transport';
  row.innerHTML = `
    <label class="transport-toggle">
      <span class="transport-dot"></span><strong>${label}</strong><input type="checkbox" checked>
    </label>
    <label class="port-control">
      <span>Порт · ${family}</span>
      <input type="text" inputmode="numeric" value="${port}" spellcheck="false" autocomplete="off" aria-label="Порт ${label} (${family})">
    </label>`;
  $('transports').append(row);
  transportInputs.set(id, { enabled: row.querySelector('[type="checkbox"]'), portInput: row.querySelector('[type="text"]') });
}

for (const [key, { value, min, max, unit, hint }] of Object.entries(policyFields)) {
  const row = document.createElement('div');
  row.className = 'slider';
  row.innerHTML = `<label for="${key}">${key}</label><output for="${key}"></output><input id="${key}" type="range" min="${min}" max="${max}" value="${value}" aria-describedby="${key}-hint"><small id="${key}-hint">${hint}</small>`;
  const field = row.querySelector('input');
  const counter = row.querySelector('output');
  const update = () => {
    counter.value = `${field.value} ${unit}`;
    field.setAttribute('aria-valuetext', counter.value);
  };
  update();
  field.addEventListener('input', update);
  $('policy-sliders').append(row);
  sliders.set(key, { field, update });
}

const selected = () => [...transportInputs].filter(([, { enabled }]) => enabled.checked).map(([id]) => id);
const portValues = () => Object.fromEntries([...transportInputs].map(([id, { portInput }]) => [id, portInput.value.trim()]));
const refreshDiagram = startDiagram($('diagram'), selected(), portValues());

function updateTransports() {
  refreshDiagram(selected(), portValues());
  invalidateOutput();
}

function status(message, isError = false) {
  $('status').textContent = message;
  $('status').toggleAttribute('data-error', isError);
}

function setOutput(value, summary = '.json') {
  output.value = value;
  $('copy').disabled = $('download').disabled = !value;
  $('output-summary').textContent = summary;
  $('identifiers').hidden = !value;
  $('server-setup').hidden = true;
  $('server-copy-status').textContent = '';
}

function showServerSetup(domain, inbounds) {
  const extra = inbounds.slice(1).map(({ port, streamSettings }) => {
    const id = streamSettings.network === 'hysteria' ? 'hy2' : streamSettings.network;
    return { id, port };
  });
  if (!extra.length) return;
  const ids = extra.map(({ id }) => id).join(',');
  const args = extra.map(({ id, port }) => `--${id}-port ${port}`).join(' ');
  serverCommand.textContent = `sudo bash setup.sh --domain ${domain} --transports ${ids} ${args}`;
  $('compose-ports').textContent = ['ports:', ...extra.map(({ id, port }) => (
    `  - "${port}:${port}/${transports[id].family.toLowerCase()}"`
  ))].join('\n');
  $('server-setup').hidden = false;
}

function invalidateOutput() {
  if (!output.value) return;
  setOutput('');
  status('Параметры изменились. Нажми «Конвертировать».');
}

function convert() {
  try {
    const credentials = readCredentials(domainInput.value, keyInput.value);
    if (lastCredentials?.domain !== credentials.domain || lastCredentials.privateKey !== credentials.privateKey) {
      lastCredentials = credentials;
      identifiers = makeIdentifiers();
    }
    const policy = policySwitch.checked
      ? Object.fromEntries([...sliders].map(([key, { field }]) => [key, field.valueAsNumber]))
      : undefined;
    const chosen = selected();
    const result = buildProfile({ ...credentials, ...identifiers, selected: chosen, ports: portValues(), policy });
    const json = JSON.stringify(result, null, 2) + '\n';
    setOutput(json, `${result.inbounds.length} inbound · JSON`);
    showServerSetup(credentials.domain, result.inbounds);
    output.scrollTop = 0;
    $('short-id').textContent = identifiers.shortId;
    $('service-id').textContent = identifiers.serviceName;
    $('service-id-row').hidden = !chosen.includes('grpc');
    status('Готово. Можно скопировать или скачать JSON.');
  } catch (error) {
    setOutput('');
    status(error.message, true);
  }
}

for (const field of [domainInput, keyInput]) {
  field.addEventListener('input', invalidateOutput);
  field.addEventListener('keydown', (event) => {
    if (event.key === 'Enter') convert();
  });
}
for (const { enabled, portInput } of transportInputs.values()) {
  enabled.addEventListener('change', () => {
    portInput.disabled = !enabled.checked;
    updateTransports();
  });
  portInput.addEventListener('input', () => {
    portInput.setAttribute('aria-invalid', String(parsePort(portInput.value.trim()) === null));
    updateTransports();
  });
  portInput.addEventListener('keydown', (event) => {
    if (event.key === 'Enter') convert();
  });
}
$('policy-fields').addEventListener('input', invalidateOutput);
policySwitch.addEventListener('change', () => {
  $('policy-fields').hidden = !policySwitch.checked;
  invalidateOutput();
});
$('policy-reset').addEventListener('click', () => {
  for (const [key, { field, update }] of sliders) {
    field.value = policyFields[key].value;
    update();
  }
  invalidateOutput();
});

$('convert').addEventListener('click', convert);
$('example').addEventListener('click', () => {
  if ((domainInput.value || keyInput.value) && !confirm('Заменить данные ноды примером?')) return;
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  keyInput.value = btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  domainInput.value = 'edge.example.com';
  setOutput('');
  status('Пример загружен · edge.example.com');
});

$('copy').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(output.value);
    status('JSON скопирован.');
  } catch {
    output.focus();
    output.select();
    status('JSON выделен. Нажми Ctrl+C или ⌘C.');
  }
});

$('copy-server').addEventListener('click', async () => {
  const feedback = $('server-copy-status');
  try {
    await navigator.clipboard.writeText(serverCommand.textContent);
    feedback.textContent = 'Команда скопирована.';
  } catch {
    window.getSelection().selectAllChildren(serverCommand);
    feedback.textContent = 'Команда выделена. Нажми Ctrl+C или ⌘C.';
  }
});

$('download').addEventListener('click', () => {
  const url = URL.createObjectURL(new Blob([output.value], { type: 'application/json' }));
  const link = document.createElement('a');
  link.href = url;
  link.download = 'remnawave.json';
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
});
