// Whitelisted, read-only device diagnostic report (no credentials, dids, names or media URLs).
import { DeviceInfo, SpecAction, SpecProp } from './Models';
import { asNumber, asString, deviceCategory } from './DeviceControls';

const SCHEMA: string = 'mijia-harmonyos-device-diagnostic/1';
const APP_VERSION: string = '0.1.0';

class DiagnosticDevice {
  category: string = '';
  online: boolean = false;
  room: string = '';
  home: string = '';
  model: string = '';
  spec_type: string = '';
  firmware: string = '';
  switch_channels: number = 0;
}

class DiagnosticProp {
  siid: number = 0;
  piid: number = 0;
  name: string = '';
  type: string = '';
  readable: boolean = false;
  writable: boolean = false;
  range: number[] = [];
}

class DiagnosticAction {
  siid: number = 0;
  aiid: number = 0;
  name: string = '';
}

class DiagnosticObserved {
  name: string = '';
  value: Object | null = null;
}

class DiagnosticReport {
  schema: string = SCHEMA;
  generated_at: string = '';
  app_version: string = APP_VERSION;
  device: DiagnosticDevice = new DiagnosticDevice();
  properties: DiagnosticProp[] = [];
  actions: DiagnosticAction[] = [];
  observed: DiagnosticObserved[] = [];
  notes: string[] = [];
}

function sanitizeValue(value: Object | null): Object | null {
  if (value === null) {
    return null;
  }
  if (typeof value === 'number') {
    const n = value as number;
    if (Number.isFinite(n) && Math.abs(n) <= 1e16) {
      return n;
    }
    return null;
  }
  if (typeof value === 'boolean') {
    return value as boolean;
  }
  if (typeof value === 'string') {
    const s = asString(value);
    return s.length > 120 ? s.substring(0, 120) : s;
  }
  return null;
}

/**
 * Builds a copyable JSON report for a device detail page.
 * values is keyed by "<siid>.<piid>" and only readable property values are included.
 */
export function buildDiagnosticReport(device: DeviceInfo, props: SpecProp[], actions: SpecAction[],
  values: Map<string, Object | null>, note: string): string {
  const report = new DiagnosticReport();
  report.generated_at = new Date().toISOString();
  report.device.category = deviceCategory(device);
  report.device.online = device.online;
  report.device.room = device.room_name;
  report.device.home = device.home_name;
  report.device.model = device.model;
  report.device.spec_type = device.spec_type;
  report.device.firmware = device.firmware;
  report.device.switch_channels = device.switch_channels.length;

  for (let i = 0; i < props.length; i++) {
    const p = props[i];
    const item = new DiagnosticProp();
    item.siid = p.siid;
    item.piid = p.piid;
    item.name = p.name;
    item.type = p.type;
    item.readable = p.readable;
    item.writable = p.writable;
    if (p.range !== null) {
      item.range = p.range;
    }
    report.properties.push(item);
    if (p.readable) {
      const key = `${p.siid}.${p.piid}`;
      if (values.has(key)) {
        const clean = sanitizeValue(values.get(key) ?? null);
        if (clean !== null) {
          const obs = new DiagnosticObserved();
          obs.name = p.name;
          obs.value = clean;
          report.observed.push(obs);
        }
      }
    }
  }
  for (let i = 0; i < actions.length; i++) {
    const a = actions[i];
    const item = new DiagnosticAction();
    item.siid = a.siid;
    item.aiid = a.aiid;
    item.name = a.name;
    report.actions.push(item);
  }
  if (note.length > 0) {
    report.notes.push(note);
  }
  return JSON.stringify(report);
}

/** Extracts a numeric property value from a values map keyed "<siid>.<piid>". */
export function observedNumber(values: Map<string, Object | null>, prop: SpecProp): number | null {
  const key = `${prop.siid}.${prop.piid}`;
  if (!values.has(key)) {
    return null;
  }
  return asNumber(values.get(key));
}
