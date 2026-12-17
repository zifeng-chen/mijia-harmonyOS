// CLI for the Mijia protocol spike. Run `npm install` once, then `node src/cli.mjs login`.
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import QRCode from 'qrcode';
import {
  ensureSession,
  getDevices,
  getHomes,
  getProps,
  getScenes,
  loadAuth,
  qrBegin,
  qrComplete,
  saveAuth,
  setProps,
} from './client.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const AUTH_FILE = path.resolve(here, '../.auth/auth.json');

function persist(auth) {
  saveAuth(AUTH_FILE, auth);
}

async function cmdLogin() {
  const auth = loadAuth(AUTH_FILE);
  const data = await qrBegin(auth);
  if (data.refreshed) {
    persist(auth);
    console.log('本地凭据仍有效，无需扫码。');
    return;
  }
  console.log('请用米家 APP 扫描下方二维码（或打开链接生成二维码）：\n');
  console.log(await QRCode.toString(data.loginUrl, { type: 'terminal', small: true }));
  console.log(data.loginUrl);
  console.log('\n等待扫码中…');
  await qrComplete(auth, data);
  persist(auth);
  console.log(`登录成功，userId=${String(auth.userId).slice(0, 4)}****，凭据已保存到 ${AUTH_FILE}`);
}

async function cmdQr() {
  const auth = loadAuth(AUTH_FILE);
  const data = await qrBegin(auth);
  persist(auth);
  if (data.refreshed) {
    console.log('本地凭据仍有效，无需扫码。');
    return;
  }
  console.log(`loginUrl=${data.loginUrl}`);
  console.log(`qr=${data.qr}`);
}

async function cmdHomes() {
  const auth = loadAuth(AUTH_FILE);
  const homes = await getHomes(auth);
  persist(auth);
  for (const home of homes) {
    console.log(`- ${home.name}  id=${home.id}  uid=${home.uid}  rooms=${(home.roomlist || []).length}`);
  }
  console.log(`共 ${homes.length} 个家庭`);
}

async function cmdDevices() {
  const auth = loadAuth(AUTH_FILE);
  const { homes, devices } = await getDevices(auth);
  persist(auth);
  for (const home of homes) {
    const list = devices.filter((d) => String(d.home_id) === String(home.id));
    console.log(`\n[${home.name}] ${list.length} 台设备`);
    for (const d of list) {
      console.log(
        `  ${d.online ? '●' : '○'} ${d.name} | ${d.model} | did=${d.did} | spec=${d.spec_type || '-'}`,
      );
    }
  }
}

async function cmdGet(did, siid, piid) {
  const auth = loadAuth(AUTH_FILE);
  const result = await getProps(auth, { did, siid: Number(siid), piid: Number(piid) });
  persist(auth);
  console.log(JSON.stringify(result, null, 2));
}

async function cmdSet(did, siid, piid, rawValue) {
  const auth = loadAuth(AUTH_FILE);
  const value = JSON.parse(rawValue);
  const result = await setProps(auth, { did, siid: Number(siid), piid: Number(piid), value });
  persist(auth);
  console.log(JSON.stringify(result, null, 2));
}

async function cmdScenes() {
  const auth = loadAuth(AUTH_FILE);
  const scenes = await getScenes(auth);
  persist(auth);
  for (const s of scenes) console.log(`- ${s.name} | scene_id=${s.scene_id} | home=${s.home_name}`);
  console.log(`共 ${scenes.length} 个手动场景`);
}

const [cmd, ...args] = process.argv.slice(2);
try {
  if (cmd === 'login') await cmdLogin();
  else if (cmd === 'qr') await cmdQr();
  else if (cmd === 'homes') await cmdHomes();
  else if (cmd === 'devices') await cmdDevices();
  else if (cmd === 'get') await cmdGet(...args);
  else if (cmd === 'set') await cmdSet(...args);
  else if (cmd === 'scenes') await cmdScenes();
  else {
    console.log('用法: node src/cli.mjs <login|homes|devices|scenes|get did siid piid|set did siid piid jsonValue>');
  }
} catch (err) {
  console.error(`失败: ${err?.message || err}`);
  process.exitCode = 1;
}
