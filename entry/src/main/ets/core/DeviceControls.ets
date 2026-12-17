// Device role classification and user-facing card text (pure functions).
// Mirrors the rules in MijiaDeck app/core/device_controls.py.
import { DeviceInfo, SpecAction, SpecProp } from './Models';

export function deviceKinds(device: DeviceInfo): Set<string> {
  const parts = new Set<string>();
  const modelParts = device.model.toLowerCase().split('.');
  for (let i = 0; i < modelParts.length; i++) {
    if (modelParts[i].length > 0) {
      parts.add(modelParts[i]);
    }
  }
  const match = device.spec_type.match(/:device:([^:]+):/);
  if (match && match.length > 1) {
    parts.add(match[1]);
  }
  return parts;
}

function intersects(kinds: Set<string>, candidates: string[]): boolean {
  for (let i = 0; i < candidates.length; i++) {
    if (kinds.has(candidates[i])) {
      return true;
    }
  }
  return false;
}

export function isLight(device: DeviceInfo): boolean {
  if (device.spec_type.includes(':device:light:')) {
    return true;
  }
  const parts = device.model.split('.');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === 'light' || parts[i] === 'lamp' || parts[i] === 'bulb') {
      return true;
    }
  }
  return false;
}

export function isSwitch(device: DeviceInfo): boolean {
  return device.spec_type.includes(':device:switch:') || device.model.includes('.switch.');
}

export function isDirectPower(device: DeviceInfo): boolean {
  if (isSwitch(device)) {
    return true;
  }
  const parts = device.model.split('.');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === 'plug' || parts[i] === 'outlet') {
      return true;
    }
  }
  return device.spec_type.includes(':device:outlet:');
}

export function isCamera(device: DeviceInfo): boolean {
  return intersects(deviceKinds(device), ['camera', 'ip-camera']);
}

export function isSpeaker(device: DeviceInfo): boolean {
  return device.model.includes('wifispeaker');
}

export function supportsCardPower(device: DeviceInfo): boolean {
  if (device.switch_channels.length > 0) {
    return false;
  }
  if (isLight(device) || isDirectPower(device)) {
    return true;
  }
  return intersects(deviceKinds(device), [
    'television', 'tv', 'washer', 'washing-machine', 'dryer',
    'air-conditioner', 'aircondition', 'airconditioner',
    'fan', 'air-purifier', 'airpurifier', 'purifier',
    'humidifier', 'dehumidifier', 'heater', 'water-heater',
  ]);
}

/** Coarse user-facing category used by detail pages and diagnostics. */
export function deviceCategory(device: DeviceInfo): string {
  if (device.switch_channels.length > 0 || isSwitch(device)) {
    return 'switch';
  }
  if (isLight(device)) {
    return 'light';
  }
  if (isSpeaker(device)) {
    return 'speaker';
  }
  if (isCamera(device)) {
    return 'camera';
  }
  if (isStatusCandidate(device)) {
    return 'sensor';
  }
  if (isDirectPower(device)) {
    return 'power';
  }
  return 'other';
}

export function hasDeviceDetails(device: DeviceInfo): boolean {
  if (device.switch_channels.length > 0 || isDirectPower(device)) {
    return false;
  }
  if (isLight(device)) {
    return device.light_features.length > 0;
  }
  return isCamera(device);
}

export function isStatusCandidate(device: DeviceInfo): boolean {
  return intersects(deviceKinds(device), [
    'sensor', 'temperature-humidity-sensor',
    'temperature-sensor', 'humidity-sensor', 'motion', 'motion-sensor',
    'magnet', 'contact-sensor', 'door', 'door-sensor', 'occupancy-sensor',
    'occupancy', 'presence', 'presence-sensor', 'human', 'air-monitor',
    'smoke', 'smoke-sensor', 'gas-sensor', 'water-leak-sensor', 'waterleak',
    'plant-monitor', 'plantmonitor',
  ]);
}

export function trayEligible(device: DeviceInfo): boolean {
  if (device.switch_channels.length > 0 || supportsCardPower(device) || isCamera(device)) {
    return true;
  }
  const kinds = deviceKinds(device);
  if (kinds.has('speaker') || kinds.has('wifispeaker')) {
    return true;
  }
  return device.metric_features.length > 0;
}

/** Fills switch_channels from did children ("<parent>.s<N>"). */
export function prepareDeviceCards(devices: DeviceInfo[]): void {
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    device.switch_channels = [];
    if (!isSwitch(device)) {
      continue;
    }
    const prefix = `${device.did}.s`;
    for (let j = 0; j < devices.length; j++) {
      const child = devices[j];
      if (child.did.startsWith(prefix)) {
        const suffix = child.did.substring(prefix.length);
        if (/^[0-9]+$/.test(suffix)) {
          device.switch_channels.push(child.did);
        }
      }
    }
  }
}

export function deviceTitle(device: DeviceInfo): string {
  if (device.switch_channels.length > 0 && !device.name.endsWith('面板')) {
    return `${device.name}面板`;
  }
  return device.name;
}

export function panelStatus(device: DeviceInfo, states: Map<string, boolean | null>): string {
  if (device.switch_channels.length === 0) {
    return '';
  }
  let known = 0;
  let on = 0;
  for (let i = 0; i < device.switch_channels.length; i++) {
    const did = device.switch_channels[i];
    if (states.has(did)) {
      const state = states.get(did);
      if (state !== null && state !== undefined) {
        known++;
        if (state) {
          on++;
        }
      }
    }
  }
  if (known !== device.switch_channels.length) {
    return '状态待确认';
  }
  if (on === 0) {
    return '全部关闭';
  }
  if (on === device.switch_channels.length) {
    return `全部开启 · ${on} 路`;
  }
  return `部分开启 · ${on} 路`;
}

export function deviceSubtitle(device: DeviceInfo, metrics: string | null,
  states: Map<string, boolean | null>): string {
  if (!device.online) {
    return `${device.room_name} · 离线`;
  }
  if (device.switch_channels.length > 0) {
    let location = device.room_name;
    if (metrics !== null && metrics.length > 0) {
      location += ` · 设备温度 ${metrics}`;
    }
    return `${location}\n${panelStatus(device, states)}`;
  }
  if (metrics !== null && metrics.length > 0) {
    return `${device.room_name} | ${metrics}`;
  }
  return device.room_name;
}

/** True for multi-channel child entries like "<parent>.s2". They live inside the panel, not the grid. */
export function isChildChannel(device: DeviceInfo): boolean {
  return /\.s[0-9]+$/.test(device.did);
}

export function findOnProp(props: SpecProp[]): SpecProp | null {
  for (let i = 0; i < props.length; i++) {
    const p = props[i];
    if (p.type === 'bool' && p.writable &&
      (p.name === 'on' || p.name.startsWith('on-') || p.name.startsWith('on_'))) {
      return p;
    }
  }
  return null;
}

export function findPropByName(props: SpecProp[], name: string): SpecProp | null {
  for (let i = 0; i < props.length; i++) {
    if (props[i].name === name) {
      return props[i];
    }
  }
  return null;
}

export function findActionByName(actions: SpecAction[], name: string): SpecAction | null {
  for (let i = 0; i < actions.length; i++) {
    if (actions[i].name === name) {
      return actions[i];
    }
  }
  return null;
}

export function asNumber(value: Object | null | undefined): number | null {
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value === 'number') {
    return value as number;
  }
  return null;
}

export function asBoolean(value: Object | null | undefined): boolean | null {
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value === 'boolean') {
    return value as boolean;
  }
  return null;
}

export function asString(value: Object | null | undefined): string {
  if (value === null || value === undefined) {
    return '';
  }
  if (typeof value === 'string') {
    return value as string;
  }
  if (typeof value === 'number' || typeof value === 'boolean') {
    return `${value}`;
  }
  return '';
}

const PROP_LABELS: Record<string, string> = {
  'on': '电源',
  'brightness': '亮度',
  'color-temperature': '色温',
  'color': '颜色',
  'temperature': '温度',
  'relative-humidity': '相对湿度',
  'humidity': '湿度',
  'volume': '音量',
  'mute-2': '静音',
  'mute': '静音',
  'mode': '模式',
  'fan-level': '风速',
  'target-temperature': '目标温度',
};

export function propLabel(name: string): string {
  const base = name.replace(/[-_][0-9]+$/, '');
  const direct = PROP_LABELS[name];
  if (direct !== undefined) {
    return direct;
  }
  const fallback = PROP_LABELS[base];
  if (fallback !== undefined) {
    return fallback;
  }
  return name;
}

/** Formats a raw boolean/number property value for display. */
export function formatPropValue(name: string, value: Object | null): string {
  if (value === null) {
    return '—';
  }
  const bool = asBoolean(value);
  if (bool !== null) {
    return bool ? '开启' : '关闭';
  }
  const num = asNumber(value);
  if (num !== null) {
    if (name === 'temperature') {
      return formatTemperature(num);
    }
    if (name === 'relative-humidity' || name === 'humidity') {
      return formatHumidity(num);
    }
    if (name === 'brightness') {
      return `${Math.round(num)}%`;
    }
    if (name === 'color-temperature') {
      return `${Math.round(num)}K`;
    }
    if (name === 'color') {
      return `#${Math.round(num).toString(16).toUpperCase().padStart(6, '0')}`;
    }
    return `${Math.round(num * 10) / 10}`;
  }
  return asString(value);
}

/** Temperature values are sometimes stored as tenths of a degree (283 = 28.3C). */
export function formatTemperature(value: number): string {
  let v = value;
  if (Math.abs(v) > 60) {
    v = v / 10;
  }
  return `${v.toFixed(1)}°C`;
}

/** Humidity values are sometimes stored as tenths of a percent (683 = 68.3%). */
export function formatHumidity(value: number): string {
  let v = value;
  if (v > 100) {
    v = v / 10;
  }
  return `${Math.round(v)}%`;
}

export function formatMetricsText(temp: number | null, hum: number | null): string {
  const parts: string[] = [];
  if (temp !== null) {
    parts.push(formatTemperature(temp));
  }
  if (hum !== null) {
    parts.push(formatHumidity(hum));
  }
  return parts.join(' ');
}

/** Readable temperature / humidity props, at most one per metric. */
export function metricProps(props: SpecProp[]): SpecProp[] {
  const out: SpecProp[] = [];
  let hasTemp = false;
  let hasHum = false;
  for (let i = 0; i < props.length; i++) {
    const p = props[i];
    if (!p.readable) {
      continue;
    }
    if (p.name === 'temperature' && !hasTemp) {
      hasTemp = true;
      out.push(p);
    } else if ((p.name === 'relative-humidity' || p.name === 'humidity') && !hasHum) {
      hasHum = true;
      out.push(p);
    }
  }
  return out;
}

/** Volume property for Xiaomi speakers: uint named "volume" with a valid range. */
export function speakerVolumeProp(props: SpecProp[]): SpecProp | null {
  for (let i = 0; i < props.length; i++) {
    const p = props[i];
    if (p.name === 'volume' && p.writable && p.range !== null && p.range.length >= 2 &&
      p.range[0] < p.range[1]) {
      return p;
    }
  }
  return null;
}

/**
 * Mute property for Xiaomi speakers: prefer "mute-2"; otherwise the first writable
 * "mute*" that is not "mute-4" (microphone mute).
 */
export function speakerMuteProp(props: SpecProp[]): SpecProp | null {
  let fallback: SpecProp | null = null;
  for (let i = 0; i < props.length; i++) {
    const p = props[i];
    if (!p.writable || p.type !== 'bool') {
      continue;
    }
    if (p.name === 'mute-2') {
      return p;
    }
    if (p.name.startsWith('mute') && p.name !== 'mute-4' && fallback === null) {
      fallback = p;
    }
  }
  return fallback;
}

export function lightPropertyKind(name: string): string {
  let normalized = name.replace('_', '-').replace(/-[0-9]+$/, '');
  if (normalized === 'brightness') {
    return 'brightness';
  }
  if (normalized === 'color-temperature') {
    return 'temperature';
  }
  if (normalized === 'color' || normalized === 'rgb') {
    return 'color';
  }
  return '';
}

/** Returns map kind -> prop for supported writable light controls. */
export function lightControls(props: SpecProp[]): Map<string, SpecProp> {
  const selected = new Map<string, SpecProp>();
  for (let i = 0; i < props.length; i++) {
    const prop = props[i];
    const kind = lightPropertyKind(prop.name);
    if (kind.length === 0 || !prop.writable) {
      continue;
    }
    if (prop.type !== 'uint' && prop.type !== 'int' && prop.type !== 'float') {
      continue;
    }
    if (kind !== 'color') {
      if (prop.range === null || prop.range.length < 2 || prop.range[0] >= prop.range[1]) {
        continue;
      }
    }
    if (kind === 'color') {
      if (prop.type !== 'uint' && prop.type !== 'int') {
        continue;
      }
      if (prop.valueList !== null && prop.valueList.length > 0) {
        continue;
      }
      if (prop.range !== null && prop.range.length >= 2 &&
        (prop.range[0] > 0 || prop.range[1] < 0xffffff)) {
        continue;
      }
    }
    if (!selected.has(kind)) {
      selected.set(kind, prop);
    }
  }
  return selected;
}
