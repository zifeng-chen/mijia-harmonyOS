// Offline demo client used only in DEBUG builds for UI preview (no network, no account).
// It subclasses MijiaClient and overrides every network-facing method with local fixtures.
import { MijiaClient, DevicePropsView, splitDid } from './MijiaClient';
import {
  DeviceInfo,
  RawHome,
  SceneInfo,
  SpecAction,
  SpecEnum,
  SpecProp,
} from './Models';
import {
  asBoolean,
  asNumber,
  deviceCategory,
  findOnProp,
  formatMetricsText,
  isStatusCandidate,
  lightControls,
  metricProps,
  prepareDeviceCards,
  speakerMuteProp,
  speakerVolumeProp,
} from './DeviceControls';

function makeProp(siid: number, piid: number, name: string, type: string, readable: boolean,
  writable: boolean, range: number[] | null, valueList: SpecEnum[] | null): SpecProp {
  const p = new SpecProp();
  p.siid = siid;
  p.piid = piid;
  p.name = name;
  p.type = type;
  p.readable = readable;
  p.writable = writable;
  p.range = range;
  p.valueList = valueList;
  return p;
}

function makeAction(siid: number, aiid: number, name: string): SpecAction {
  const a = new SpecAction();
  a.siid = siid;
  a.aiid = aiid;
  a.name = name;
  return a;
}

function makeDevice(did: string, name: string, model: string, specType: string, room: string,
  online: boolean, firmware: string): DeviceInfo {
  const d = new DeviceInfo();
  d.did = did;
  d.name = name;
  d.model = model;
  d.spec_type = specType;
  d.room_name = room;
  d.home_name = '我的家';
  d.online = online;
  d.firmware = firmware;
  return d;
}

const LIGHT_FULL: string = 'urn:miot-spec-v2:device:light:0000A001:yeelink-ceiling1:1';
const LIGHT_SIMPLE: string = 'urn:miot-spec-v2:device:light:0000A001:yeelink-lamp1:1';
const SWITCH_SPEC: string = 'urn:miot-spec-v2:device:switch:0000A003:xiaomi-panel:1';
const SENSOR_SPEC: string = 'urn:miot-spec-v2:device:temperature-humidity-sensor:0000A00A:miaomiaoce-t2:1';
const SPEAKER_SPEC: string = 'urn:miot-spec-v2:device:speaker:0000A011:xiaomi-l05c:1';
const CAMERA_SPEC: string = 'urn:miot-spec-v2:device:camera:0000A01C:chuangmi-021a04:1';
const PLUG_SPEC: string = 'urn:miot-spec-v2:device:outlet:0000A002:cuco-plug:1';
const AC_SPEC: string = 'urn:miot-spec-v2:device:air-conditioner:0000A004:xiaomi-mt0:1';

export class DemoMijiaClient extends MijiaClient {
  private values: Map<string, Object | null> = new Map<string, Object | null>();
  lastSpeakerCommand: string = '';

  constructor() {
    super('', '');
    this.seed();
  }

  private seed(): void {
    this.setVal('demo-light-ceiling', 2, 1, true);
    this.setVal('demo-light-ceiling', 2, 2, 80);
    this.setVal('demo-light-ceiling', 2, 3, 4500);
    this.setVal('demo-light-ceiling', 2, 4, 0xFFE4B5);
    this.setVal('demo-light-lamp', 2, 1, false);
    this.setVal('demo-light-lamp', 2, 2, 40);
    this.setVal('demo-panel', 1, 1, true);
    this.setVal('demo-panel', 2, 1, false);
    this.setVal('demo-panel', 3, 1, true);
    this.setVal('demo-sensor', 2, 1, 24.6);
    this.setVal('demo-sensor', 2, 2, 58.3);
    this.setVal('demo-speaker', 2, 1, 35);
    this.setVal('demo-speaker', 2, 2, false);
    this.setVal('demo-camera', 2, 1, true);
    this.setVal('demo-plug', 2, 1, false);
    this.setVal('demo-ac', 2, 1, false);
    this.setVal('demo-parent-light', 2, 1, true);
  }

  private stateKey(hardwareDid: string, siid: number, piid: number): string {
    return `${hardwareDid}:${siid}.${piid}`;
  }

  private setVal(hardwareDid: string, siid: number, piid: number, value: Object | null): void {
    this.values.set(this.stateKey(hardwareDid, siid, piid), value);
  }

  private getVal(hardwareDid: string, siid: number, piid: number): Object | null {
    const key = this.stateKey(hardwareDid, siid, piid);
    const v = this.values.get(key);
    return v === undefined ? null : v;
  }

  // ---------- data ----------

  override async getHomes(): Promise<RawHome[]> {
    const home: RawHome = {
      id: 'demo-home-1',
      name: '我的家',
      uid: 1001,
      roomlist: [
        { name: '客厅', dids: ['demo-light-ceiling', 'demo-panel', 'demo-speaker', 'demo-camera'] },
        { name: '餐厅', dids: ['demo-sensor'] },
        { name: '卧室', dids: ['demo-light-lamp', 'demo-ac'] },
        { name: '书房', dids: ['demo-plug'] },
      ],
    };
    const second: RawHome = {
      id: 'demo-home-2',
      name: '父母家',
      uid: 1002,
      roomlist: [
        { name: '客厅', dids: ['demo-parent-light'] },
      ],
    };
    return [home, second];
  }

  override async getDevices(): Promise<DeviceInfo[]> {
    const devices: DeviceInfo[] = [
      makeDevice('demo-light-ceiling', '客厅吸顶灯', 'yeelink.light.ceiling1', LIGHT_FULL, '客厅', true, '1.2.6_0021'),
      makeDevice('demo-light-lamp', '卧室台灯', 'yeelink.light.lamp1', LIGHT_SIMPLE, '卧室', true, '2.0.4_0018'),
      makeDevice('demo-panel', '客厅主灯面板', 'xiaomi.switch.panel', SWITCH_SPEC, '客厅', true, '1.0.1_0009'),
      makeDevice('demo-panel.s1', '餐厅主灯', 'xiaomi.switch.panel', SWITCH_SPEC, '客厅', true, '1.0.1_0009'),
      makeDevice('demo-panel.s2', '走廊灯', 'xiaomi.switch.panel', SWITCH_SPEC, '客厅', true, '1.0.1_0009'),
      makeDevice('demo-panel.s3', '氛围灯', 'xiaomi.switch.panel', SWITCH_SPEC, '客厅', true, '1.0.1_0009'),
      makeDevice('demo-sensor', '餐厅温湿度计', 'miaomiaoce.sensor_ht.t2', SENSOR_SPEC, '餐厅', true, '1.0.0_0112'),
      makeDevice('demo-speaker', '小爱音箱', 'xiaomi.wifispeaker.l05c', SPEAKER_SPEC, '客厅', true, '1.76.1'),
      makeDevice('demo-camera', '客厅摄像头', 'chuangmi.camera.021a04', CAMERA_SPEC, '客厅', true, '4.3.1_0001'),
      makeDevice('demo-plug', '书房插座', 'cuco.plug.v3', PLUG_SPEC, '书房', true, '1.1.1_0012'),
      makeDevice('demo-ac', '卧室空调', 'xiaomi.aircondition.mt0', AC_SPEC, '卧室', false, '3.2.4_0007'),
      makeDevice('demo-parent-light', '父母家客厅灯', 'yeelink.light.ceiling1', LIGHT_FULL, '客厅', true, '1.2.6_0021'),
    ];
    const parent = devices[11];
    parent.home_name = '父母家';
    prepareDeviceCards(devices);
    return devices;
  }

  override async getScenes(): Promise<SceneInfo[]> {
    const a = new SceneInfo();
    a.scene_id = 'demo-scene-1';
    a.name = '回家模式';
    a.home_id = 'demo-home-1';
    a.home_name = '我的家';
    const b = new SceneInfo();
    b.scene_id = 'demo-scene-2';
    b.name = '晚安模式';
    b.home_id = 'demo-home-1';
    b.home_name = '我的家';
    const c = new SceneInfo();
    c.scene_id = 'demo-scene-3';
    c.name = '观影模式';
    c.home_id = 'demo-home-1';
    c.home_name = '我的家';
    return [a, b, c];
  }

  // ---------- spec ----------

  private buildProps(device: DeviceInfo, siid: number): SpecProp[] {
    const category = deviceCategory(device);
    const out: SpecProp[] = [];
    if (category === 'light') {
      out.push(makeProp(2, 1, 'on', 'bool', true, true, null, null));
      out.push(makeProp(2, 2, 'brightness', 'uint', true, true, [1, 100, 1], null));
      if (device.model === 'yeelink.light.ceiling1') {
        out.push(makeProp(2, 3, 'color-temperature', 'uint', true, true, [2700, 6500, 1], null));
        out.push(makeProp(2, 4, 'color', 'uint', true, true, [0, 16777215, 1], null));
      }
    } else if (category === 'switch') {
      if (device.switch_channels.length > 0) {
        // Panel parent: read-only aggregate mirror of every channel.
        for (let ch = 1; ch <= device.switch_channels.length; ch++) {
          out.push(makeProp(ch, 1, 'on', 'bool', true, false, null, null));
        }
      } else {
        const addr = splitDid(device.did);
        out.push(makeProp(addr.siid > 0 ? addr.siid : 2, 1, 'on', 'bool', true, true, null, null));
      }
    } else if (category === 'sensor') {
      out.push(makeProp(2, 1, 'temperature', 'float', true, false, [-40, 125, 0.1], null));
      out.push(makeProp(2, 2, 'relative-humidity', 'float', true, false, [0, 100, 1], null));
    } else if (category === 'speaker') {
      out.push(makeProp(2, 1, 'volume', 'uint', true, true, [1, 100, 1], null));
      out.push(makeProp(2, 2, 'mute-2', 'bool', true, true, null, null));
    } else {
      out.push(makeProp(2, 1, 'on', 'bool', true, true, null, null));
    }
    return out;
  }

  private buildActions(device: DeviceInfo): SpecAction[] {
    const category = deviceCategory(device);
    if (category === 'speaker') {
      return [
        makeAction(3, 1, 'execute-text-directive'),
        makeAction(3, 2, 'previous'),
        makeAction(3, 3, 'next'),
      ];
    }
    return [];
  }

  override async getDevicePropsView(device: DeviceInfo): Promise<DevicePropsView> {
    const addr = splitDid(device.did);
    const view = new DevicePropsView();
    view.hardwareDid = addr.hardwareDid;
    view.siid = addr.siid;
    const all = this.buildProps(device, addr.siid);
    const filtered: SpecProp[] = [];
    for (let i = 0; i < all.length; i++) {
      if (addr.siid <= 0 || all[i].siid === addr.siid) {
        filtered.push(all[i]);
      }
    }
    view.props = filtered;
    view.actions = this.buildActions(device);
    return view;
  }

  // ---------- properties ----------

  override async readPowerStates(devices: DeviceInfo[]): Promise<Map<string, boolean | null>> {
    const out = new Map<string, boolean | null>();
    for (let i = 0; i < devices.length; i++) {
      const device = devices[i];
      if (!device.online) {
        continue;
      }
      try {
        const view = await this.getDevicePropsView(device);
        if (device.switch_channels.length > 0) {
          continue;
        }
        const prop = findOnProp(view.props);
        if (prop === null) {
          continue;
        }
        const value = asBoolean(this.getVal(view.hardwareDid, prop.siid, prop.piid));
        out.set(device.did, value);
      } catch (e) {
        // ignore demo failure
      }
    }
    return out;
  }

  override async togglePower(device: DeviceInfo): Promise<boolean> {
    const view = await this.getDevicePropsView(device);
    const prop = findOnProp(view.props);
    if (prop === null) {
      throw new Error('该设备不支持快捷开关');
    }
    const current = asBoolean(this.getVal(view.hardwareDid, prop.siid, prop.piid)) ?? false;
    const next = !current;
    this.setVal(view.hardwareDid, prop.siid, prop.piid, next);
    return next;
  }

  override async readProps(hardwareDid: string, props: SpecProp[]): Promise<Map<string, Object | null>> {
    const out = new Map<string, Object | null>();
    for (let i = 0; i < props.length; i++) {
      const p = props[i];
      if (!p.readable) {
        continue;
      }
      out.set(`${p.siid}.${p.piid}`, this.getVal(hardwareDid, p.siid, p.piid));
    }
    return out;
  }

  override async writeProp(hardwareDid: string, siid: number, piid: number, value: Object): Promise<void> {
    this.setVal(hardwareDid, siid, piid, value);
  }

  override async runAction(hardwareDid: string, siid: number, aiid: number, input?: Object[]): Promise<void> {
    if (input !== undefined && input.length > 0) {
      const text = input[0];
      if (typeof text === 'string') {
        this.lastSpeakerCommand = text as string;
      }
    }
  }

  override async readMetrics(devices: DeviceInfo[]): Promise<Map<string, string>> {
    const out = new Map<string, string>();
    for (let i = 0; i < devices.length; i++) {
      const device = devices[i];
      if (!device.online || !isStatusCandidate(device)) {
        continue;
      }
      const props = metricProps(this.buildProps(device, 0));
      let temp: number | null = null;
      let hum: number | null = null;
      for (let k = 0; k < props.length; k++) {
        const value = asNumber(this.getVal(device.did, props[k].siid, props[k].piid));
        if (props[k].name === 'temperature') {
          temp = value;
        } else {
          hum = value;
        }
      }
      const text = formatMetricsText(temp, hum);
      if (text.length > 0) {
        out.set(device.did, text);
      }
    }
    return out;
  }

  // Exposed for quick sanity checks of the demo rules.
  hasLightControls(device: DeviceInfo): boolean {
    return lightControls(this.buildProps(device, 0)).size > 0;
  }

  hasSpeakerControls(device: DeviceInfo): boolean {
    const props = this.buildProps(device, 0);
    return speakerVolumeProp(props) !== null && speakerMuteProp(props) !== null;
  }
}
