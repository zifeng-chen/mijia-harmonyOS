// Extra read-only protocol checks: speaker props read + camera vendor authorization probe.
import crypto from 'node:crypto';
import fs from 'node:fs';
import { apiRequest, getProps } from './client.mjs';

const auth = JSON.parse(fs.readFileSync(new URL('../.auth/auth.json', import.meta.url), 'utf8'));
const { devices } = JSON.parse(fs.readFileSync(new URL('../.auth/devices.json', import.meta.url), 'utf8'));

async function fetchSpec(specType) {
  const res = await fetch(`https://miot-spec.org/miot-spec-v2/instance?type=${encodeURIComponent(specType)}`, {
    signal: AbortSignal.timeout(15000),
  });
  const data = await res.json();
  const props = [];
  for (const svc of data.services || []) {
    if (svc.type?.split(':')[3] === 'device-information') continue;
    for (const p of svc.properties || []) {
      props.push({ siid: svc.iid, piid: p.iid, name: p.type.split(':')[3], format: p.format, access: p.access || [], range: p['value-range'] });
    }
  }
  return props;
}

// --- speaker: read volume + mute ---
const speaker = devices.find((d) => d.isOnline && /wifispeaker/.test(d.model) && /l05c/.test(d.model));
if (speaker) {
  const props = await fetchSpec(speaker.spec_type);
  const vol = props.find((p) => p.name === 'volume');
  const mute = props.find((p) => p.name === 'mute-2') || props.find((p) => p.name.startsWith('mute') && p.name !== 'mute-4');
  console.log('speaker spec props:', props.filter((p) => /volume|mute|play/.test(p.name)).map((p) => `${p.name}(${p.siid}.${p.piid})`).join(', '));
  if (vol && mute) {
    const res = await getProps(auth, [
      { did: speaker.did, siid: vol.siid, piid: vol.piid },
      { did: speaker.did, siid: mute.siid, piid: mute.piid },
    ]);
    console.log('speaker props read:', res);
  }
}

// --- camera: miss_get_vendor probe (read-only authorization; no video) ---
const cameras = devices.filter((d) => d.isOnline && /camera/i.test(d.model));
for (const cam of cameras) {
  const { publicKey } = crypto.generateKeyPairSync('x25519');
  const pubHex = Buffer.from(publicKey.export({ format: 'jwk' }).x, 'base64url').toString('hex');
  try {
    const r = await apiRequest(auth, '/v2/device/miss_get_vendor', {
      did: String(cam.did), app_pubkey: pubHex, support_vendors: 'TUTK_CS2_MTP',
    });
    const vp = r.vendor_params || {};
    console.log(`camera ${cam.model}: vendor=${r.vendor} protocol=${r.vendor === 4 ? 'CS2' : 'unrecognized'} fields=`, {
      p2p_id: typeof vp.p2p_id === 'string' && vp.p2p_id.length > 0,
      init_string: typeof vp.init_string === 'string' && vp.init_string.length > 0,
      public_key_hex64: /^[0-9a-fA-F]{64}$/.test(String(r.public_key || '')),
      sign: typeof r.sign === 'string' && r.sign.length > 0,
    });
  } catch (err) {
    console.log(`camera ${cam.model}: miss_get_vendor failed: ${err.message} code=${err.code ?? ''}`);
  }
}

// --- read camera power property (if spec has on) ---
for (const cam of cameras) {
  try {
    const props = await fetchSpec(cam.spec_type);
    const on = props.find((p) => p.name === 'on' && p.access.includes('read'));
    if (on) {
      const r = await getProps(auth, { did: cam.did, siid: on.siid, piid: on.piid });
      console.log(`camera ${cam.model} power prop:`, { code: r.code, value: r.value });
    } else {
      console.log(`camera ${cam.model}: no readable 'on' prop in spec`);
    }
  } catch (err) {
    console.log(`camera ${cam.model} power read failed: ${err.message}`);
  }
}

const power = apiRequest; // keep import used
void power;
