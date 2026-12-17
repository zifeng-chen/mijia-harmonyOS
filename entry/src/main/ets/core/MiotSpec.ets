// MIoT specification loader (miot-spec.org) + flattener + in-memory cache.
import { httpGet } from './Http';
import { DeviceDetail, SpecAction, SpecEnum, SpecProp } from './Models';

interface RawSpecEnum {
  value?: number;
  description?: string;
  comment?: string;
}

interface RawSpecProp {
  iid?: number;
  type?: string;
  description?: string;
  comment?: string;
  format?: string;
  access?: string[];
  valueRange?: number[];
  valueList?: RawSpecEnum[];
}

interface RawSpecAction {
  iid?: number;
  type?: string;
  description?: string;
  comment?: string;
}

interface RawSpecService {
  iid?: number;
  type?: string;
  description?: string;
  properties?: RawSpecProp[];
  actions?: RawSpecAction[];
}

interface RawSpec {
  description?: string;
  services?: RawSpecService[];
}

class NamedItem {
  name: string = '';
  siid: number = 0;
  iid: number = 0;
}

function dedupeNames(items: NamedItem[], iidKey: string): void {
  for (let pass = 0; pass < 2; pass++) {
    const counts = new Map<string, number>();
    for (let i = 0; i < items.length; i++) {
      const n = items[i].name;
      counts.set(n, (counts.get(n) ?? 0) + 1);
    }
    let changed = false;
    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      const count = counts.get(item.name) ?? 0;
      if (count > 1) {
        if (pass === 0) {
          item.name = `${item.name}-${item.siid}`;
        } else if (iidKey === 'aiid') {
          item.name = `${item.name}-${item.iid}`;
        } else {
          item.name = `${item.name}-${item.iid}`;
        }
        changed = true;
      }
    }
    if (!changed) {
      break;
    }
  }
}

export function flattenSpec(raw: RawSpec): DeviceDetail {
  const detail = new DeviceDetail();
  const propNames: NamedItem[] = [];
  const actionNames: NamedItem[] = [];
  const services = raw.services ?? [];
  for (let s = 0; s < services.length; s++) {
    const svc = services[s];
    const typeParts = (svc.type ?? '').split(':');
    if (typeParts.length > 3 && typeParts[3] === 'device-information') {
      continue;
    }
    const siid = svc.iid ?? 0;
    const props = svc.properties ?? [];
    for (let i = 0; i < props.length; i++) {
      const p = props[i];
      const parts = (p.type ?? '').split(':');
      const name = parts.length > 3 ? parts[3] : (p.type ?? '');
      const format = p.format ?? '';
      let propType = format;
      if (format.startsWith('int')) {
        propType = 'int';
      } else if (format.startsWith('uint')) {
        propType = 'uint';
      }
      const access = p.access ?? [];
      const prop = new SpecProp();
      prop.siid = siid;
      prop.piid = p.iid ?? 0;
      prop.name = name;
      prop.desc = p.description ?? '';
      prop.type = propType;
      prop.readable = access.indexOf('read') >= 0;
      prop.writable = access.indexOf('write') >= 0;
      if (p.valueRange !== undefined && p.valueRange !== null) {
        prop.range = p.valueRange;
      }
      if (p.valueList !== undefined && p.valueList !== null) {
        const list: SpecEnum[] = [];
        const rawList = p.valueList;
        for (let k = 0; k < rawList.length; k++) {
          const item = rawList[k];
          const entry = new SpecEnum();
          entry.value = item.value ?? 0;
          entry.description = item.description ?? '';
          entry.desc_zh_cn = item.comment ?? '';
          list.push(entry);
        }
        prop.valueList = list;
      }
      detail.props.push(prop);
      const named = new NamedItem();
      named.name = name;
      named.siid = siid;
      named.iid = p.iid ?? 0;
      propNames.push(named);
    }
    const actions = svc.actions ?? [];
    for (let i = 0; i < actions.length; i++) {
      const a = actions[i];
      const parts = (a.type ?? '').split(':');
      const name = parts.length > 3 ? parts[3] : (a.type ?? '');
      const act = new SpecAction();
      act.siid = siid;
      act.aiid = a.iid ?? 0;
      act.name = name;
      act.desc = a.description ?? '';
      detail.actions.push(act);
      const named = new NamedItem();
      named.name = name;
      named.siid = siid;
      named.iid = a.iid ?? 0;
      actionNames.push(named);
    }
  }
  dedupeNames(propNames, 'piid');
  dedupeNames(actionNames, 'aiid');
  for (let i = 0; i < propNames.length; i++) {
    detail.props[i].name = propNames[i].name;
  }
  for (let i = 0; i < actionNames.length; i++) {
    detail.actions[i].name = actionNames[i].name;
  }
  return detail;
}

export class MiotSpecRepository {
  private cache: Map<string, DeviceDetail> = new Map<string, DeviceDetail>();

  getCached(specType: string): DeviceDetail | null {
    const hit = this.cache.get(specType);
    return hit === undefined ? null : hit;
  }

  async fetch(specType: string): Promise<DeviceDetail> {
    if (specType.length === 0) {
      throw new Error('设备缺少规格类型（spec_type），暂不支持控制');
    }
    const cached = this.cache.get(specType);
    if (cached !== undefined) {
      return cached;
    }
    const url = `https://miot-spec.org/miot-spec-v2/instance?type=${encodeURIComponent(specType)}`;
    const headers: Record<string, string> = { 'Accept': 'application/json' };
    const res = await httpGet(url, headers, 8000, 12000);
    if (res.status !== 200) {
      throw new Error(`获取设备规格失败（HTTP ${res.status}）`);
    }
    const sanitized = res.body.split('"value-range"').join('"valueRange"').split('"value-list"').join('"valueList"');
    const raw = JSON.parse(sanitized) as RawSpec;
    const detail = flattenSpec(raw);
    this.cache.set(specType, detail);
    return detail;
  }
}
