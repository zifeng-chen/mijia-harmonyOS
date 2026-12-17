#!/usr/bin/env node
// 校验工程前提：两个产品 bundleName、设备类型、签名配置与 profile 的 bundle-name 是否匹配。
// 用法（Mac 上）：node scripts/verify-signing.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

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
const readJson5 = (file) => JSON.parse(stripJson5Comments(fs.readFileSync(file, 'utf8')));

let ok = true;
const fail = (msg) => { ok = false; console.log(`  FAIL  ${msg}`); };
const pass = (msg) => console.log(`  PASS  ${msg}`);

const profile = readJson5(path.join(root, 'build-profile.json5'));
const app = readJson5(path.join(root, 'AppScope/app.json5'));
const moduleJson = readJson5(path.join(root, 'entry/src/main/module.json5'));
const expected = {
  default: 'cn.izifeng.www.mijia',
  beta: 'cn.izifeng.www.mijiaBeta',
};

console.log('1) 产品与包名');
const products = new Map((profile.app.products || []).map((p) => [p.name, p]));
for (const [name, bundle] of Object.entries(expected)) {
  const product = products.get(name);
  if (!product) { fail(`缺少 product: ${name}`); continue; }
  if (product.bundleName !== bundle) fail(`product ${name} 的 bundleName=${product.bundleName}，期望 ${bundle}`);
  else pass(`product ${name} -> ${bundle}`);
}
if (app.app?.bundleName !== expected.default) {
  fail(`AppScope/app.json5 bundleName=${app.app?.bundleName}，期望 ${expected.default}`);
} else pass(`AppScope 默认 bundleName = ${expected.default}`);

console.log('2) 设备类型');
const devices = moduleJson.module?.deviceTypes || [];
for (const d of ['phone', 'tablet', '2in1']) {
  if (!devices.includes(d)) fail(`deviceTypes 缺少 ${d}`);
}
if (devices.includes('phone') && devices.includes('tablet') && devices.includes('2in1')) pass('deviceTypes = phone, tablet, 2in1（折叠屏随 phone/tablet 适配）');

console.log('3) 权限');
const perms = (moduleJson.module?.requestPermissions || []).map((p) => p.name);
if (perms.includes('ohos.permission.INTERNET')) pass('INTERNET 权限已声明');
else fail('缺少 ohos.permission.INTERNET');

console.log('3.5) SDK 版本（最低兼容 HarmonyOS 6 / API 20）');
for (const [name, product] of products) {
  if (product.compatibleSdkVersion !== '6.0.0(20)') {
    fail(`product ${name} compatibleSdkVersion=${product.compatibleSdkVersion}，期望 6.0.0(20)（HarmonyOS 6）`);
  } else pass(`product ${name} compatibleSdkVersion = 6.0.0(20)`);
}

console.log('4) 签名配置');
const configs = new Map((profile.app?.signingConfigs || []).map((c) => [c.name, c]));
if (configs.size === 0) {
  fail('signingConfigs 为空：请在 DevEco Studio 配置签名（beta=测试签名 / release=上架签名），或填写 signing/signing.json 后运行 node scripts/apply-signing.mjs');
}
for (const [productName, bundle] of Object.entries(expected)) {
  const product = products.get(productName);
  const cfgName = product?.signingConfig;
  if (!cfgName) {
    if (productName === 'default' && process.env.REQUIRE_RELEASE_SIGNING !== '1') {
      console.log('  WARN  product default 未绑定上架签名（测试阶段可暂不配置；上架前必须配置 release 签名，或用 REQUIRE_RELEASE_SIGNING=1 强制校验）');
      continue;
    }
    fail(`product ${productName} 未绑定 signingConfig`);
    continue;
  }
  const cfg = configs.get(cfgName);
  if (!cfg) { fail(`product ${productName} 指向不存在的 signingConfig: ${cfgName}`); continue; }
  const m = cfg.material || {};
  let localOk = true;
  const checkFile = (key) => {
    if (!m[key] || !fs.existsSync(m[key])) { fail(`[${cfgName}] material.${key} 不存在: ${m[key] || '(空)'}`); localOk = false; }
  };
  checkFile('storeFile');
  checkFile('profile');
  checkFile('certpath');
  if (localOk) {
    let text = '';
    try { text = fs.readFileSync(m.profile, 'utf8'); } catch { /* ignore */ }
    const matched = text.match(/"bundle-name"\s*:\s*"([^"]+)"/);
    if (!matched) {
      console.log(`  WARN  [${cfgName}] 无法从 profile 读取 bundle-name（二进制或格式变化），请人工确认 profile 对应 ${bundle}`);
    } else if (matched[1] !== bundle) {
      fail(`[${cfgName}] profile 的 bundle-name=${matched[1]}，与 product ${productName} 的 ${bundle} 不匹配`);
      localOk = false;
    } else {
      pass(`[${cfgName}] profile bundle-name = ${bundle}`);
    }
    if (localOk) pass(`product ${productName} -> signingConfig ${cfgName}（文件齐全）`);
  }
}

console.log(ok ? '\n全部通过 ✅' : '\n存在未通过项 ❌');
process.exit(ok ? 0 : 1);
