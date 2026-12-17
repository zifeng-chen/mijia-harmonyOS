// Bridge between the app and its service card (FormExtensionAbility):
// cache file + formId registry + update helper. Shared by HomeView/QuickControlView and QuickCardAbility.
import { fileIo } from '@kit.CoreFileKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { DeviceInfo } from './Models';
import { supportsCardPower } from './DeviceControls';

export class CardItem {
  did: string = '';
  name: string = '';
  stateText: string = '';
  on: boolean = false;
  canPower: boolean = false;
  online: boolean = true;
}

export class CardSnapshot {
  updatedAt: number = 0;
  onlineCount: number = 0;
  deviceCount: number = 0;
  items: CardItem[] = [];
  message: string = '';
}

const CACHE_FILE: string = 'card_cache.json';
const IDS_FILE: string = 'form_ids.json';
const MAX_CARD_ITEMS: number = 4;

function readJsonText(path: string): string {
  try {
    if (!fileIo.accessSync(path)) {
      return '';
    }
    return fileIo.readTextSync(path);
  } catch (e) {
    return '';
  }
}

function writeJsonText(path: string, text: string): void {
  try {
    const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, text);
    fileIo.closeSync(file);
  } catch (e) {
    // best effort
  }
}

export function buildCardSnapshot(devices: DeviceInfo[], powerStates: Map<string, boolean | null>,
  message: string): CardSnapshot {
  const snapshot = new CardSnapshot();
  snapshot.updatedAt = Date.now();
  snapshot.message = message;
  snapshot.deviceCount = devices.length;
  let online = 0;
  const candidates: DeviceInfo[] = [];
  for (let i = 0; i < devices.length; i++) {
    const d = devices[i];
    if (d.online) {
      online++;
    }
    if (!/\.s[0-9]+$/.test(d.did) && supportsCardPower(d)) {
      candidates.push(d);
    }
  }
  snapshot.onlineCount = online;
  candidates.sort((a: DeviceInfo, b: DeviceInfo): number => {
    if (a.online !== b.online) {
      return a.online ? -1 : 1;
    }
    if (a.room_name !== b.room_name) {
      return a.room_name < b.room_name ? -1 : 1;
    }
    return 0;
  });
  for (let i = 0; i < candidates.length && snapshot.items.length < MAX_CARD_ITEMS; i++) {
    const d = candidates[i];
    const item = new CardItem();
    item.did = d.did;
    item.name = d.name;
    item.online = d.online;
    const state = powerStates.get(d.did);
    const known = state !== undefined && state !== null;
    item.on = state === true;
    item.canPower = d.online && known;
    item.stateText = !d.online ? '离线' : (known ? (item.on ? '已开启' : '已关闭') : '状态待确认');
    snapshot.items.push(item);
  }
  return snapshot;
}

function cardTime(ts: number): string {
  const d = new Date(ts);
  const hh = d.getHours() < 10 ? `0${d.getHours()}` : `${d.getHours()}`;
  const mm = d.getMinutes() < 10 ? `0${d.getMinutes()}` : `${d.getMinutes()}`;
  return `${hh}:${mm}`;
}

/** Flattened binding data for the card's LocalStorage. */
export function cardBindingData(snapshot: CardSnapshot): Record<string, Object> {
  const i1 = snapshot.items.length > 0 ? snapshot.items[0] : null;
  const i2 = snapshot.items.length > 1 ? snapshot.items[1] : null;
  const i3 = snapshot.items.length > 2 ? snapshot.items[2] : null;
  const i4 = snapshot.items.length > 3 ? snapshot.items[3] : null;
  return {
    'updated': `${cardTime(snapshot.updatedAt)} 更新`,
    'onlineText': `${snapshot.onlineCount}/${snapshot.deviceCount} 在线`,
    'count': snapshot.items.length,
    'message': snapshot.message,
    'hasMessage': snapshot.message.length > 0,
    'name1': i1 !== null ? i1.name : '',
    'state1': i1 !== null ? i1.stateText : '',
    'did1': i1 !== null ? i1.did : '',
    'on1': i1 !== null ? i1.on : false,
    'can1': i1 !== null ? i1.canPower : false,
    'name2': i2 !== null ? i2.name : '',
    'state2': i2 !== null ? i2.stateText : '',
    'did2': i2 !== null ? i2.did : '',
    'on2': i2 !== null ? i2.on : false,
    'can2': i2 !== null ? i2.canPower : false,
    'name3': i3 !== null ? i3.name : '',
    'state3': i3 !== null ? i3.stateText : '',
    'did3': i3 !== null ? i3.did : '',
    'on3': i3 !== null ? i3.on : false,
    'can3': i3 !== null ? i3.canPower : false,
    'name4': i4 !== null ? i4.name : '',
    'state4': i4 !== null ? i4.stateText : '',
    'did4': i4 !== null ? i4.did : '',
    'on4': i4 !== null ? i4.on : false,
    'can4': i4 !== null ? i4.canPower : false,
  };
}

export function writeCardSnapshot(filesDir: string, snapshot: CardSnapshot): void {
  writeJsonText(`${filesDir}/${CACHE_FILE}`, JSON.stringify(snapshot));
}

export function readCardSnapshot(filesDir: string): CardSnapshot | null {
  const text = readJsonText(`${filesDir}/${CACHE_FILE}`);
  if (text.length === 0) {
    return null;
  }
  try {
    const parsed = JSON.parse(text) as CardSnapshot;
    if (parsed.items === undefined || parsed.items === null) {
      parsed.items = [];
    }
    return parsed;
  } catch (e) {
    return null;
  }
}

export function readFormIds(filesDir: string): string[] {
  const text = readJsonText(`${filesDir}/${IDS_FILE}`);
  if (text.length === 0) {
    return [];
  }
  try {
    const parsed = JSON.parse(text) as string[];
    if (parsed === undefined || parsed === null) {
      return [];
    }
    return parsed;
  } catch (e) {
    return [];
  }
}

export function writeFormIds(filesDir: string, ids: string[]): void {
  writeJsonText(`${filesDir}/${IDS_FILE}`, JSON.stringify(ids));
}

export function registerFormId(filesDir: string, formId: string): void {
  const ids = readFormIds(filesDir);
  if (ids.indexOf(formId) < 0) {
    ids.push(formId);
    writeFormIds(filesDir, ids);
  }
}

export function unregisterFormId(filesDir: string, formId: string): void {
  const ids = readFormIds(filesDir);
  const next: string[] = [];
  for (let i = 0; i < ids.length; i++) {
    if (ids[i] !== formId) {
      next.push(ids[i]);
    }
  }
  writeFormIds(filesDir, next);
}

/** Writes the cache and refreshes every registered card (best effort). */
export async function publishCard(filesDir: string, snapshot: CardSnapshot): Promise<void> {
  writeCardSnapshot(filesDir, snapshot);
  const ids = readFormIds(filesDir);
  if (ids.length === 0) {
    return;
  }
  const binding = formBindingData.createFormBindingData(cardBindingData(snapshot));
  for (let i = 0; i < ids.length; i++) {
    try {
      await formProvider.updateForm(ids[i], binding);
    } catch (e) {
      // card may have been removed; ignore
    }
  }
}
