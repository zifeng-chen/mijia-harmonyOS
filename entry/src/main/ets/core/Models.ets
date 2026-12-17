// Data models shared by protocol and UI layers.

export class AuthData {
  ua: string = '';
  ssecurity: string = '';
  userId: string = '';
  cUserId: string = '';
  passToken: string = '';
  serviceToken: string = '';
  deviceId: string = '';
  pass_o: string = '';
  uLocale: string = 'zh_CN';
  expireTime: number = 0;
  saveTime: number = 0;
}

export class DeviceInfo {
  did: string = '';
  name: string = '';
  model: string = '';
  home_name: string = '';
  room_name: string = '';
  online: boolean = false;
  spec_type: string = '';
  switch_channels: string[] = [];
  light_features: string[] = [];
  metric_features: string[] = [];
  firmware: string = '';
}

export class SceneInfo {
  scene_id: string = '';
  name: string = '';
  home_id: string = '';
  home_name: string = '';
}

export class SpecEnum {
  value: number = 0;
  description: string = '';
  desc_zh_cn: string = '';
}

export class SpecProp {
  siid: number = 0;
  piid: number = 0;
  name: string = '';
  desc: string = '';
  type: string = '';
  readable: boolean = false;
  writable: boolean = false;
  range: number[] | null = null;
  valueList: SpecEnum[] | null = null;
}

export class SpecAction {
  siid: number = 0;
  aiid: number = 0;
  name: string = '';
  desc: string = '';
}

export class DeviceDetail {
  props: SpecProp[] = [];
  actions: SpecAction[] = [];
}

export class PropValue {
  did: string = '';
  siid: number = 0;
  piid: number = 0;
  code: number = -1;
  value: Object | null = null;
}

export class ApiError extends Error {
  code: number = 0;

  constructor(message: string, code: number = 0) {
    super(message);
    this.name = 'ApiError';
    this.code = code;
  }
}

/** QR login ticket returned by account.xiaomi.com/longPolling/loginUrl. */
export class QrLoginTicket {
  loginUrl: string = '';
  qr: string = '';
  lp: string = '';
}

// ---------- raw cloud shapes ----------

export interface RawRoom {
  name?: string;
  dids?: string[];
}

export interface RawHome {
  id?: string;
  name?: string;
  uid?: number;
  roomlist?: RawRoom[];
}

export interface RawDevice {
  did?: string;
  name?: string;
  model?: string;
  spec_type?: string;
  isOnline?: boolean;
  online?: boolean;
  firmware_version?: string;
  home_id?: string;
}

export interface RawScene {
  scene_id?: string;
  name?: string;
  home_id?: string;
}

export interface RawGetHomeDeviceList {
  device_info?: RawDevice[];
  has_more?: boolean;
  max_did?: string;
}

export interface RawHomeMergedResult {
  homelist?: RawHome[];
}

export interface RawSceneListResult {
  manual_scene_info_list?: RawScene[];
}

export interface RawPropResult {
  did?: string;
  siid?: number;
  piid?: number;
  code?: number;
  value?: Object | null;
}
