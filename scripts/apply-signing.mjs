#!/usr/bin/env node
// 读取 signing/signing.json，把两套签名（beta 测试签名 / release 上架签名）写入 build-profile.json5。
// 用法：node scripts/apply-signing.mjs
// 说明：口令会以明文写入 build-profile.json5（该文件若提交请勿带口令）；若 DevEco 要求密文/自动签名，
//       可直接在 DevEco Studio 的 Signing Configs 界面配置同名配置（beta / release）后跳过本脚本。
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const profilePath = path.join(root, 'build-profile.json5');
const signingJson = path.join(root, 'signing/signing.json');

function stripJson5Comments(text) {
  let out = '';
  let inString = false;
  let quote = '';
  let escape = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    const n = text[i + 1];
    if (inString) {
      out += c;
      if (escape) escape = false;
      else if (c === '\\') escape = true;
      else if (c === quote) inString = false;
      continue;
    }
    if (c === '"' || c === "'") { inString = true; quote = c; out += c; continue; }
    if (c === '/' && n === '/') { while (i < text.length && text[i] !== '\n') i++; out += '\n'; continue; }
    if (c === '/' && n === '*') { i += 2; while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) i++; i++; continue; }
    out += c;
  }
  return out.replace(/,\s*([}\]])/g, '$1');
}

const parse = (file) => JSON.parse(stripJson5Comments(fs.readFileSync(file, 'utf8')));

if (!fs.existsSync(signingJson)) {
  console.error('缺少 signing/signing.json（可从 signing/signing.example.json 复制后填写）。');
  process.exit(1);
}

const signing = parse(signingJson);
const profile = parse(profilePath);
const required = ['beta', 'release'];
for (const name of required) {
  if (!signing[name]) {
    console.error(`signing.json 缺少 "${name}" 配置`);
    process.exit(1);
  }
}

const configs = [];
for (const name of required) {
  const s = signing[name];
  const abs = (p) => (path.isAbsolute(p) ? p : path.join(root, p));
  const material = {
    certpath: abs(s.certpath),
    storePassword: s.storePassword,
    keyAlias: s.keyAlias,
    keyPassword: s.keyPassword,
    profile: abs(s.profile),
    signAlg: s.signAlg || 'SHA256withECDSA',
    storeFile: abs(s.storeFile),
  };
  for (const key of ['certpath', 'profile', 'storeFile']) {
    if (!fs.existsSync(material[key])) {
      console.error(`[${name}] 找不到文件: ${material[key]}`);
      process.exit(1);
    }
  }
  configs.push({ name, type: s.type || 'HarmonyOS', material });
}

profile.app.signingConfigs = configs;
for (const product of profile.app.products) {
  if (product.name === 'beta') product.signingConfig = 'beta';
  else if (product.name === 'default') product.signingConfig = 'release';
}

fs.writeFileSync(profilePath, `${JSON.stringify(profile, null, 2)}\n`, 'utf8');
console.log('已写入 build-profile.json5：');
for (const product of profile.app.products) {
  console.log(`  product ${product.name} -> bundleName ${product.bundleName}, signingConfig ${product.signingConfig}`);
}
console.log('下一步：node scripts/verify-signing.mjs 校验 bundleName 与 profile 是否匹配。');
