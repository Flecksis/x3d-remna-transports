const NGINX_SOCKET = '/dev/shm/nginx.sock';
export const BASE_PORT = 443;

export const transports = {
  hy2: { label: 'Hysteria2', port: 443, network: 'hysteria', family: 'UDP' },
  grpc: { label: 'gRPC', port: 8443, network: 'grpc', family: 'TCP' },
  xhttp: { label: 'XHTTP', port: 4443, network: 'xhttp', family: 'TCP' },
};

export const policyFields = {
  connIdle: { value: 86400, min: 1, max: 172800, unit: 'с', hint: 'Тайм-аут простоя' },
  handshake: { value: 50, min: 1, max: 180, unit: 'с', hint: 'Тайм-аут рукопожатия' },
  bufferSize: { value: 16384, min: -1, max: 32768, unit: 'КБ', hint: 'Буфер на запрос (-1 отключает ограничение)' },
  uplinkOnly: { value: 50, min: 0, max: 180, unit: 'с', hint: 'Ожидание после закрытия downlink' },
  downlinkOnly: { value: 50, min: 0, max: 180, unit: 'с', hint: 'Ожидание после закрытия uplink' },
};

export function readCredentials(host, key) {
  const domain = host.trim().toLowerCase().replace(/\.$/, '');
  const privateKey = key.trim();
  const label = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/;
  if (domain.length > 253 || !domain.includes('.') || !domain.split('.').every((part) => label.test(part)) || /^\d+$/.test(domain.split('.').at(-1))) {
    throw new Error('Укажи домен ноды, например edge.example.com.');
  }
  if (!/^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$/.test(privateKey)) {
    throw new Error('Вставь приватный ключ X25519 из Remnawave (43 символа).');
  }
  return { domain, privateKey };
}

export function makeIdentifiers() {
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  const shortId = Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
  const [value] = crypto.getRandomValues(new Uint32Array(1));
  return { shortId, serviceName: `stream.${100000000 + (value % 900000000)}` };
}

export function parsePort(value) {
  const port = Number(value);
  return /^[0-9]{1,5}$/.test(value) && port >= 1 && port <= 65535 ? port : null;
}

export function buildProfile({ domain, privateKey, shortId, serviceName, selected = [], ports = {}, policy }) {
  const inboundPorts = {};
  const usedPorts = new Map([[`${BASE_PORT}/TCP`, 'VLESS Reality']]);
  for (const id of selected) {
    const transport = transports[id];
    const port = parsePort(ports[id] ?? transport.port);
    if (port === null) throw new Error(`${transport.label}: укажи целый порт от 1 до 65535.`);
    const address = `${port}/${transport.family}`;
    if (usedPorts.has(address)) {
      throw new Error(`${transport.label}: порт ${address} уже используется для ${usedPorts.get(address)}.`);
    }
    inboundPorts[id] = port;
    usedPorts.set(address, transport.label);
  }

  const realitySettings = {
    dest: NGINX_SOCKET, show: false, xver: 1, spiderX: '',
    shortIds: [shortId], privateKey, serverNames: [domain],
  };
  const prefix = domain.split('.')[0];
  const vless = (tag, port, network, transportSettings = {}) => ({
    tag: `${prefix}-${tag}-${port}`,
    port,
    listen: '0.0.0.0',
    protocol: 'vless',
    settings: { clients: [], decryption: 'none' },
    sniffing: { enabled: true, destOverride: ['http', 'tls', 'quic'] },
    streamSettings: { network, security: 'reality', ...transportSettings, realitySettings },
  });
  const profile = {
    log: { loglevel: 'warning' },
    dns: { servers: [{ address: 'https://dns.google/dns-query', skipFallback: false }], queryStrategy: 'UseIPv4' },
    inbounds: [vless('vless', BASE_PORT, 'tcp')],
    outbounds: [{ tag: 'DIRECT', protocol: 'freedom' }, { tag: 'BLOCK', protocol: 'blackhole' }],
    routing: { rules: [
      { ip: ['geoip:private'], type: 'field', outboundTag: 'BLOCK' },
      { type: 'field', protocol: ['bittorrent'], outboundTag: 'BLOCK' },
    ] },
  };

  if (selected.includes('hy2')) {
    const port = inboundPorts.hy2;
    const { network } = transports.hy2;
    profile.inbounds.push({
      tag: `${prefix}-hy2-${port}`, port, listen: '0.0.0.0', protocol: 'hysteria',
      settings: { clients: [], version: 2 },
      streamSettings: {
        network, security: 'tls', finalmask: { quicParams: { debug: false, congestion: 'bbr' } },
        tlsSettings: {
          alpn: ['h3'],
          certificates: [{ keyFile: '/dev/shm/hysteria_key.pem', certificateFile: '/dev/shm/hysteria_cert.pem' }],
        },
        hysteriaSettings: { version: 2 },
      },
    });
  }
  if (selected.includes('grpc')) {
    profile.inbounds.push(vless('grpc', inboundPorts.grpc, transports.grpc.network, {
      grpcSettings: { multiMode: false, serviceName },
    }));
  }
  if (selected.includes('xhttp')) {
    profile.inbounds.push(vless('xhttp', inboundPorts.xhttp, transports.xhttp.network, {
      xhttpSettings: { mode: 'auto', path: '/', noGRPCHeader: false, xPaddingBytes: '100-1000', scMaxBufferedPosts: 30, scMaxEachPostBytes: '1000000' },
    }));
  }
  if (policy) profile.policy = { levels: { '0': policy } };
  return profile;
}
