// Device detail page: native controls per device category (light / panel / speaker / sensor / camera / other).
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { MijiaClient } from '../core/MijiaClient';
import { DeviceInfo, SpecAction, SpecProp } from '../core/Models';
import {
  asBoolean,
  asNumber,
  deviceCategory,
  findActionByName,
  findOnProp,
  formatPropValue,
  isLight,
  isSpeaker,
  lightControls,
  metricProps,
  propLabel,
  speakerMuteProp,
  speakerVolumeProp,
} from '../core/DeviceControls';
import { buildDiagnosticReport } from '../core/Diagnostics';
import { ChannelSwitchRow } from './components/ChannelSwitchRow';

interface ColorPreset {
  name: string;
  value: number;
  hex: string;
}

const COLOR_PRESETS: ColorPreset[] = [
  { name: '暖白', value: 0xFFE4B5, hex: '#FFE4B5' },
  { name: '正白', value: 0xFFFFFF, hex: '#FFFFFF' },
  { name: '暖黄', value: 0xFFD27F, hex: '#FFD27F' },
  { name: '橙', value: 0xFF7043, hex: '#FF7043' },
  { name: '红', value: 0xE53935, hex: '#E53935' },
  { name: '绿', value: 0x43A047, hex: '#43A047' },
  { name: '蓝', value: 0x1E88E5, hex: '#1E88E5' },
  { name: '紫', value: 0x8E24AA, hex: '#8E24AA' },
];

const POLL_INTERVAL_MS: number = 2000;
const UNKNOWN: string = '未知';

@Component
export struct DeviceDetailView {
  device: DeviceInfo = new DeviceInfo();
  channelDevices: DeviceInfo[] = [];
  client: MijiaClient = new MijiaClient('', '');
  onClose: () => void = () => {
  };

  @State loading: boolean = true;
  @State errorText: string = '';
  @State props: SpecProp[] = [];
  @State actions: SpecAction[] = [];
  @State values: Map<string, Object | null> = new Map<string, Object | null>();
  @State busy: boolean = false;
  @State statusText: string = '';

  @State brightnessPos: number = 0;
  @State brightnessText: string = '—';
  @State tempPos: number = 0;
  @State tempText: string = '—';
  @State draggingBrightness: boolean = false;
  @State draggingTemp: boolean = false;

  @State volumePos: number = 0;
  @State volumeText: string = '—';
  @State draggingVolume: boolean = false;
  @State speakerText: string = '';
  @State sendingText: boolean = false;
  @State lastCommand: string = '';

  @State showDiag: boolean = false;
  @State diagText: string = '';

  private hardwareDid: string = '';
  private pollTimer: number = -1;

  aboutToAppear(): void {
    this.loadSpec();
  }

  aboutToDisappear(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  // ---------- data ----------

  private async loadSpec(): Promise<void> {
    this.loading = true;
    this.errorText = '';
    try {
      const view = await this.client.getDevicePropsView(this.device);
      this.hardwareDid = view.hardwareDid;
      this.props = view.props;
      this.actions = view.actions;
      this.loading = false;
      await this.refresh();
      this.startPolling();
    } catch (e) {
      const err = e as Error;
      this.loading = false;
      this.errorText = err.message.length > 0 ? err.message : '读取设备规格失败';
    }
  }

  private startPolling(): void {
    if (this.pollTimer >= 0) {
      return;
    }
    this.pollTimer = setInterval(() => {
      this.refresh();
    }, POLL_INTERVAL_MS);
  }

  private async refresh(): Promise<void> {
    if (this.busy || this.loading) {
      return;
    }
    if (this.draggingBrightness || this.draggingTemp || this.draggingVolume) {
      return;
    }
    const readable: SpecProp[] = [];
    for (let i = 0; i < this.props.length; i++) {
      if (this.props[i].readable) {
        readable.push(this.props[i]);
      }
    }
    if (readable.length === 0 || !this.device.online) {
      return;
    }
    try {
      const map = await this.client.readProps(this.hardwareDid, readable);
      this.values = map;
      this.syncSliderText();
    } catch (e) {
      // keep previous values; next poll retries
    }
  }

  private async manualRefresh(): Promise<void> {
    await this.refresh();
    promptAction.showToast({ message: '已刷新', duration: 1000 });
  }

  // ---------- helpers ----------

  private category(): string {
    return deviceCategory(this.device);
  }

  private categoryLabel(): string {
    const c = this.category();
    if (c === 'light') {
      return '灯光';
    }
    if (c === 'switch') {
      return '开关面板';
    }
    if (c === 'speaker') {
      return '小爱音箱';
    }
    if (c === 'camera') {
      return '摄像头';
    }
    if (c === 'sensor') {
      return '传感器';
    }
    if (c === 'power') {
      return '插座';
    }
    return '设备';
  }

  private isPanelParent(): boolean {
    return this.device.switch_channels.length > 0;
  }

  private propValue(prop: SpecProp): Object | null {
    const key = `${prop.siid}.${prop.piid}`;
    const v = this.values.get(key);
    return v === undefined ? null : v;
  }

  private powerProp(): SpecProp | null {
    if (this.isPanelParent()) {
      return null;
    }
    return findOnProp(this.props);
  }

  private powerValue(): boolean | null {
    const prop = this.powerProp();
    if (prop === null) {
      return null;
    }
    return asBoolean(this.propValue(prop));
  }

  private adjustmentsAllowed(): boolean {
    if (!this.device.online || this.busy) {
      return false;
    }
    const prop = this.powerProp();
    if (prop === null) {
      return true;
    }
    return this.powerValue() === true;
  }

  private brightnessProp(): SpecProp | null {
    const map = lightControls(this.props);
    const p = map.get('brightness');
    return p === undefined ? null : p;
  }

  private tempProp(): SpecProp | null {
    const map = lightControls(this.props);
    const p = map.get('temperature');
    return p === undefined ? null : p;
  }

  private colorProp(): SpecProp | null {
    const map = lightControls(this.props);
    const p = map.get('color');
    return p === undefined ? null : p;
  }

  /** Converts a 0..100 slider position to a device value aligned to the spec range/step. */
  private fromSlider(prop: SpecProp, pos: number, brightnessMode: boolean): number {
    const range = prop.range;
    if (range === null || range.length < 2) {
      return pos;
    }
    const low = range[0];
    const high = range[1];
    let raw = brightnessMode ? (high * pos) / 100 : low + ((high - low) * pos) / 100;
    const step = range.length > 2 && range[2] > 0 ? range[2] : 1;
    raw = Math.round((raw - low) / step) * step + low;
    if (raw < low) {
      raw = low;
    }
    if (raw > high) {
      raw = high;
    }
    return prop.type === 'float' ? Math.round(raw * 100) / 100 : Math.round(raw);
  }

  private brightnessPercent(prop: SpecProp, value: number): number {
    const range = prop.range;
    if (range === null || range.length < 2 || range[1] <= 0) {
      return 0;
    }
    return Math.round(100 * value / range[1]);
  }

  private tempFraction(prop: SpecProp, value: number): number {
    const range = prop.range;
    if (range === null || range.length < 2 || range[1] <= range[0]) {
      return 0;
    }
    const f = (value - range[0]) / (range[1] - range[0]);
    return Math.max(0, Math.min(1, f));
  }

  private syncSliderText(): void {
    if (!this.draggingBrightness) {
      const prop = this.brightnessProp();
      if (prop !== null) {
        const v = asNumber(this.propValue(prop));
        if (v !== null) {
          const pos = Math.round(100 * Math.max(0, Math.min(1, v / (prop.range !== null ? prop.range[1] : 100))));
          this.brightnessPos = pos;
          this.brightnessText = `${this.brightnessPercent(prop, v)}%`;
        }
      }
    }
    if (!this.draggingTemp) {
      const prop = this.tempProp();
      if (prop !== null) {
        const v = asNumber(this.propValue(prop));
        if (v !== null) {
          this.tempPos = Math.round(this.tempFraction(prop, v) * 100);
          this.tempText = `${Math.round(v)}K`;
        }
      }
    }
    if (!this.draggingVolume) {
      const prop = speakerVolumeProp(this.props);
      if (prop !== null) {
        const v = asNumber(this.propValue(prop));
        if (v !== null && prop.range !== null) {
          const fraction = (v - prop.range[0]) / (prop.range[1] - prop.range[0]);
          this.volumePos = Math.round(Math.max(0, Math.min(1, fraction)) * 100);
          this.volumeText = `${Math.round(v)}`;
        }
      }
    }
  }

  // ---------- writes ----------

  private async writePropValue(prop: SpecProp, value: Object, okMessage: string): Promise<void> {
    if (this.busy || !this.device.online) {
      return;
    }
    this.busy = true;
    this.statusText = '正在设置…';
    try {
      await this.client.writeProp(this.hardwareDid, prop.siid, prop.piid, value);
      const merged = new Map<string, Object | null>(this.values);
      merged.set(`${prop.siid}.${prop.piid}`, value);
      this.values = merged;
      this.statusText = '';
      if (okMessage.length > 0) {
        promptAction.showToast({ message: okMessage, duration: 1400 });
      }
      this.syncSliderText();
      this.busy = false;
      // Read back: some lamps change power state themselves after a brightness write.
      await this.refresh();
    } catch (e) {
      const err = e as Error;
      this.statusText = '';
      this.busy = false;
      promptAction.showToast({ message: `设置失败：${err.message}`, duration: 2200 });
    }
  }

  private async setPower(next: boolean): Promise<void> {
    const prop = this.powerProp();
    if (prop === null || this.busy || !this.device.online) {
      return;
    }
    if (next === this.powerValue()) {
      return;
    }
    await this.writePropValue(prop, next, `${next ? '已打开' : '已关闭'}「${this.device.name}」`);
  }

  private commitBrightness(pos: number): void {
    const prop = this.brightnessProp();
    if (prop === null || !this.adjustmentsAllowed()) {
      return;
    }
    const value = this.fromSlider(prop, pos, true);
    this.writePropValue(prop, value, '');
  }

  private commitTemp(pos: number): void {
    const prop = this.tempProp();
    if (prop === null || !this.adjustmentsAllowed()) {
      return;
    }
    const value = this.fromSlider(prop, pos, false);
    this.writePropValue(prop, value, '');
  }

  private commitColor(value: number): void {
    const prop = this.colorProp();
    if (prop === null || !this.adjustmentsAllowed()) {
      return;
    }
    this.writePropValue(prop, value, '已切换颜色');
  }

  private commitVolume(pos: number): void {
    const prop = speakerVolumeProp(this.props);
    if (prop === null || prop.range === null || !this.device.online || this.busy) {
      return;
    }
    const low = prop.range[0];
    const high = prop.range[1];
    const step = prop.range.length > 2 && prop.range[2] > 0 ? prop.range[2] : 1;
    let raw = low + ((high - low) * pos) / 100;
    raw = Math.round((raw - low) / step) * step + low;
    raw = Math.max(low, Math.min(high, raw));
    this.writePropValue(prop, Math.round(raw), '');
  }

  private async setMute(next: boolean): Promise<void> {
    const prop = speakerMuteProp(this.props);
    if (prop === null || this.busy || !this.device.online) {
      return;
    }
    const current = asBoolean(this.propValue(prop));
    if (next === current) {
      return;
    }
    await this.writePropValue(prop, next, next ? '已静音' : '已取消静音');
  }

  private async runNamedAction(name: string, input?: Object[], okMessage?: string): Promise<void> {
    if (this.busy || !this.device.online) {
      return;
    }
    const action = findActionByName(this.actions, name);
    if (action === null) {
      promptAction.showToast({ message: `该设备不支持「${name}」`, duration: 1800 });
      return;
    }
    this.busy = true;
    try {
      await this.client.runAction(this.hardwareDid, action.siid, action.aiid, input);
      if (okMessage !== undefined && okMessage.length > 0) {
        promptAction.showToast({ message: okMessage, duration: 1500 });
      }
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `执行失败：${err.message}`, duration: 2200 });
    } finally {
      this.busy = false;
    }
  }

  private async sendSpeakerText(): Promise<void> {
    const text = this.speakerText.trim();
    if (text.length === 0 || this.sendingText || this.busy) {
      return;
    }
    const action = findActionByName(this.actions, 'execute-text-directive');
    if (action === null) {
      promptAction.showToast({ message: '该设备不支持文字指令', duration: 1800 });
      return;
    }
    this.sendingText = true;
    try {
      const input: Object[] = [text, 0];
      await this.client.runAction(this.hardwareDid, action.siid, action.aiid, input);
      this.lastCommand = `已告诉小爱同学：${text}`;
      this.speakerText = '';
      promptAction.showToast({ message: this.lastCommand, duration: 1800 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `发送失败：${err.message}`, duration: 2200 });
    } finally {
      this.sendingText = false;
    }
  }

  private openDiagnostics(): void {
    try {
      const note = this.device.online ? '' : 'device offline at report time';
      this.diagText = buildDiagnosticReport(this.device, this.props, this.actions, this.values, note);
      this.showDiag = true;
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `诊断生成失败：${err.message}`, duration: 2500 });
    }
  }

  private async copyDiagnostics(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.diagText);
      await pasteboard.getSystemPasteboard().setData(data);
      promptAction.showToast({ message: '诊断报告已复制', duration: 1500 });
    } catch (e) {
      promptAction.showToast({ message: '复制失败', duration: 1500 });
    }
  }

  // ---------- builders ----------

  @Builder
  headerBar() {
    Row({ space: 8 }) {
      Button('返回')
        .fontSize(13)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .height(34)
        .onClick(() => {
          this.onClose();
        })
      Column({ space: 2 }) {
        Text(this.device.name)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0F172A')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.categoryLabel()} · ${this.device.room_name}${this.device.online ? '' : ' · 离线'}`)
          .fontSize(12)
          .fontColor('#64748B')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button('诊断')
        .fontSize(12)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .height(32)
        .padding({ left: 9, right: 9 })
        .margin({ right: 4 })
        .onClick(() => {
          this.openDiagnostics();
        })
      Button('刷新')
        .fontSize(12)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .height(32)
        .padding({ left: 9, right: 9 })
        .onClick(() => {
          this.manualRefresh();
        })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 8 })
  }

  @Builder
  sectionTitle(title: string) {
    Text(title)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor('#64748B')
      .width('100%')
      .padding({ left: 4, top: 6, bottom: 2 })
  }

  @Builder
  statusBanner() {
    if (this.statusText.length > 0) {
      Text(this.statusText)
        .fontSize(12)
        .fontColor('#00A870')
        .width('100%')
        .padding({ left: 4, bottom: 4 })
    }
  }

  @Builder
  powerCard() {
    Row() {
      Column({ space: 3 }) {
        Text('电源')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#0F172A')
        Text(this.powerValue() === null ? '状态待确认' : (this.powerValue() === true ? '已开启' : '已关闭'))
          .fontSize(12)
          .fontColor(this.powerValue() === true ? '#00A870' : '#64748B')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.busy) {
        LoadingProgress()
          .width(26)
          .height(26)
          .color('#00A870')
      } else {
        Toggle({ type: ToggleType.Switch, isOn: this.powerValue() === true })
          .selectedColor('#00CC92')
          .enabled(this.device.online)
          .onChange((isOn: boolean) => {
            this.setPower(isOn);
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: 14, bottom: 14 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E2E8F0' })
  }

  @Builder
  lightCard() {
    Column({ space: 12 }) {
      if (this.brightnessProp() !== null) {
        Row() {
          Text('亮度')
            .fontSize(14)
            .fontColor('#0F172A')
          Blank()
          Text(this.brightnessText)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#334155')
        }
        .width('100%')

        Slider({
          value: this.brightnessPos,
          min: 0,
          max: 100,
          step: 1,
          style: SliderStyle.OutSet,
        })
          .width('100%')
          .blockColor('#00CC92')
          .selectedColor('#00CC92')
          .trackColor('#E2E8F0')
          .enabled(this.adjustmentsAllowed())
          .onChange((value: number, mode: SliderChangeMode) => {
            this.brightnessPos = Math.round(value);
            const prop = this.brightnessProp();
            if (prop !== null) {
              const deviceValue = this.fromSlider(prop, this.brightnessPos, true);
              this.brightnessText = `${this.brightnessPercent(prop, deviceValue)}%`;
            }
            if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
              this.draggingBrightness = true;
            } else {
              this.draggingBrightness = false;
              this.commitBrightness(this.brightnessPos);
            }
          })
      }

      if (this.tempProp() !== null) {
        Row() {
          Text('色温')
            .fontSize(14)
            .fontColor('#0F172A')
          Blank()
          Text(this.tempText)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#334155')
        }
        .width('100%')

        Slider({
          value: this.tempPos,
          min: 0,
          max: 100,
          step: 1,
          style: SliderStyle.OutSet,
        })
          .width('100%')
          .blockColor('#FFB74D')
          .selectedColor('#FFB74D')
          .trackColor('#E2E8F0')
          .enabled(this.adjustmentsAllowed())
          .onChange((value: number, mode: SliderChangeMode) => {
            this.tempPos = Math.round(value);
            const prop = this.tempProp();
            if (prop !== null) {
              const deviceValue = this.fromSlider(prop, this.tempPos, false);
              this.tempText = `${Math.round(deviceValue)}K`;
            }
            if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
              this.draggingTemp = true;
            } else {
              this.draggingTemp = false;
              this.commitTemp(this.tempPos);
            }
          })
      }

      if (this.colorProp() !== null) {
        Row() {
          Text('颜色')
            .fontSize(14)
            .fontColor('#0F172A')
          Blank()
          Text(this.colorText())
            .fontSize(13)
            .fontColor('#64748B')
        }
        .width('100%')

        Grid() {
          ForEach(COLOR_PRESETS, (preset: ColorPreset) => {
            GridItem() {
              Column({ space: 4 }) {
                Row()
                  .width(30)
                  .height(30)
                  .borderRadius(15)
                  .backgroundColor(preset.hex)
                  .border({
                    width: this.isColorSelected(preset.value) ? 3 : 1,
                    color: this.isColorSelected(preset.value) ? '#0F172A' : '#CBD5E1',
                  })
                Text(preset.name)
                  .fontSize(11)
                  .fontColor('#64748B')
              }
              .width('100%')
              .height(58)
              .justifyContent(FlexAlign.Center)
              .onClick(() => {
                this.commitColor(preset.value);
              })
            }
          }, (preset: ColorPreset) => preset.name)
        }
        .columnsTemplate('1fr 1fr 1fr 1fr')
        .rowsGap(4)
        .columnsGap(4)
        .width('100%')
        .height(120)
        .enabled(this.adjustmentsAllowed())

        if (!this.adjustmentsAllowed() && this.device.online) {
          Text('先打开灯光，再调节亮度、色温或颜色')
            .fontSize(12)
            .fontColor('#94A3B8')
            .width('100%')
        }
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E2E8F0' })
  }

  private colorValue(): number | null {
    const prop = this.colorProp();
    if (prop === null) {
      return null;
    }
    return asNumber(this.propValue(prop));
  }

  private colorText(): string {
    const prop = this.colorProp();
    if (prop === null) {
      return '—';
    }
    const value = this.propValue(prop);
    if (value === null) {
      return '—';
    }
    return formatPropValue('color', value);
  }

  private isColorSelected(value: number): boolean {
    return this.colorValue() === value;
  }

  @Builder
  channelCard() {
    Column({ space: 8 }) {
      Row() {
        Text('开关路数')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#0F172A')
        Blank()
        Text(`${this.channelDevices.length} 路`)
          .fontSize(12)
          .fontColor('#64748B')
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      Text('面板本体仅展示信息，请操作对应灯路')
        .fontSize(12)
        .fontColor('#94A3B8')
        .width('100%')
        .padding({ left: 4 })

      ForEach(this.channelDevices, (channel: DeviceInfo) => {
        ChannelSwitchRow({
          device: channel,
          client: this.client,
        })
      }, (channel: DeviceInfo) => channel.did)
    }
    .width('100%')
  }

  @Builder
  metricCard() {
    Row({ space: 10 }) {
      ForEach(metricProps(this.props), (prop: SpecProp) => {
        Column({ space: 6 }) {
          Text(propLabel(prop.name))
            .fontSize(12)
            .fontColor('#64748B')
          Text(formatPropValue(prop.name, this.propValue(prop)))
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor('#0F172A')
        }
        .layoutWeight(1)
        .padding({ top: 14, bottom: 14, left: 12, right: 12 })
        .backgroundColor('#FFFFFF')
        .borderRadius(16)
        .border({ width: 1, color: '#E2E8F0' })
        .alignItems(HorizontalAlign.Start)
      }, (prop: SpecProp) => `${prop.siid}.${prop.piid}`)
    }
    .width('100%')
  }

  @Builder
  speakerCard() {
    Column({ space: 12 }) {
      Text('播放控制')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor('#0F172A')
        .width('100%')

      Row() {
        Text('音量')
          .fontSize(14)
          .fontColor('#0F172A')
        Blank()
        Text(this.volumeText)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#334155')
      }
      .width('100%')

      Slider({
        value: this.volumePos,
        min: 0,
        max: 100,
        step: 1,
        style: SliderStyle.OutSet,
      })
        .width('100%')
        .blockColor('#00CC92')
        .selectedColor('#00CC92')
        .trackColor('#E2E8F0')
        .enabled(this.device.online && !this.busy && speakerVolumeProp(this.props) !== null)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.volumePos = Math.round(value);
          const prop = speakerVolumeProp(this.props);
          if (prop !== null && prop.range !== null) {
            const low = prop.range[0];
            const high = prop.range[1];
            this.volumeText = `${Math.round(low + ((high - low) * this.volumePos) / 100)}`;
          }
          if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
            this.draggingVolume = true;
          } else {
            this.draggingVolume = false;
            this.commitVolume(this.volumePos);
          }
        })

      Row() {
        Column({ space: 2 }) {
          Text('静音')
            .fontSize(14)
            .fontColor('#0F172A')
          Text(this.muteText())
            .fontSize(12)
            .fontColor('#64748B')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Toggle({ type: ToggleType.Switch, isOn: this.muteValue() === true })
          .selectedColor('#00CC92')
          .enabled(this.device.online && !this.busy && speakerMuteProp(this.props) !== null)
          .onChange((isOn: boolean) => {
            this.setMute(isOn);
          })
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })

      Row({ space: 10 }) {
        Button('上一首')
          .fontSize(14)
          .fontColor('#0F172A')
          .backgroundColor('#EEF2F6')
          .layoutWeight(1)
          .height(42)
          .enabled(this.device.online && !this.busy)
          .onClick(() => {
            this.runNamedAction('previous', undefined, '上一首');
          })
        Button('下一首')
          .fontSize(14)
          .fontColor('#0F172A')
          .backgroundColor('#EEF2F6')
          .layoutWeight(1)
          .height(42)
          .enabled(this.device.online && !this.busy)
          .onClick(() => {
            this.runNamedAction('next', undefined, '下一首');
          })
      }
      .width('100%')

      Divider()
        .color('#EEF2F6')

      Text('对小爱同学说')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor('#0F172A')
        .width('100%')

      Row({ space: 8 }) {
        TextInput({ text: this.speakerText, placeholder: '例如：打开客厅灯 / 播放周杰伦' })
          .fontSize(14)
          .layoutWeight(1)
          .height(42)
          .backgroundColor('#F8FAFC')
          .borderRadius(10)
          .enabled(this.device.online && !this.sendingText)
          .onChange((value: string) => {
            this.speakerText = value;
          })
        Button(this.sendingText ? '发送中' : '发送')
          .fontSize(14)
          .fontColor('#FFFFFF')
          .backgroundColor('#00A870')
          .height(42)
          .enabled(this.device.online && !this.sendingText && !this.busy && this.speakerText.trim().length > 0)
          .onClick(() => {
            this.sendSpeakerText();
          })
      }
      .width('100%')

      if (this.lastCommand.length > 0) {
        Text(this.lastCommand)
          .fontSize(12)
          .fontColor('#00A870')
          .width('100%')
      }

      Text('播放/暂停按钮在米家协议里对应静音切换，这里直接使用「静音」开关。')
        .fontSize(12)
        .fontColor('#94A3B8')
        .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E2E8F0' })
  }

  private muteValue(): boolean | null {
    const prop = speakerMuteProp(this.props);
    if (prop === null) {
      return null;
    }
    return asBoolean(this.propValue(prop));
  }

  private muteText(): string {
    const v = this.muteValue();
    if (v === null) {
      return '状态待确认';
    }
    return v ? '已静音' : '未静音';
  }

  @Builder
  cameraCard() {
    Column({ space: 8 }) {
      Text('实时画面')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor('#E2E8F0')
        .width('100%')
        .textAlign(TextAlign.Start)
      Text('摄像头 P2P 预览模块尚未接入')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .width('100%')
      Text('当前页面先提供设备信息、指示灯开关与诊断报告；实时视频链路（授权 → 中继 → PPPP → 解码）将在摄像头模块完成后接入。')
        .fontSize(12)
        .fontColor('#94A3B8')
        .lineHeight(18)
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .height(170)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#0F172A')
    .borderRadius(16)
  }

  @Builder
  genericPropsCard() {
    Column({ space: 10 }) {
      ForEach(this.genericProps(), (prop: SpecProp) => {
        Row() {
          Column({ space: 2 }) {
            Text(propLabel(prop.name))
              .fontSize(14)
              .fontColor('#0F172A')
            Text(prop.name)
              .fontSize(11)
              .fontColor('#94A3B8')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(prop.writable ? '可写' : '只读')
            .fontSize(11)
            .fontColor(prop.writable ? '#00A870' : '#94A3B8')
            .margin({ right: 12 })

          Text(formatPropValue(prop.name, this.propValue(prop)))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#334155')
        }
        .width('100%')
      }, (prop: SpecProp) => `${prop.siid}.${prop.piid}`)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E2E8F0' })
  }

  private genericProps(): SpecProp[] {
    const out: SpecProp[] = [];
    for (let i = 0; i < this.props.length; i++) {
      const p = this.props[i];
      if (!p.readable) {
        continue;
      }
      if (p.name === 'on' || p.name === 'temperature' || p.name === 'relative-humidity' ||
        p.name === 'humidity' || p.name === 'volume' || p.name.startsWith('mute')) {
        continue;
      }
      if (isLight(this.device) && (p.name === 'brightness' || p.name === 'color-temperature' || p.name === 'color')) {
        continue;
      }
      out.push(p);
    }
    return out;
  }

  @Builder
  infoCard() {
    Column({ space: 10 }) {
      this.infoRow('房间', this.device.room_name)
      this.infoRow('家庭', this.device.home_name)
      this.infoRow('在线状态', this.device.online ? '在线' : '离线')
      this.infoRow('型号', this.device.model.length > 0 ? this.device.model : UNKNOWN)
      this.infoRow('固件版本', this.device.firmware.length > 0 ? this.device.firmware : UNKNOWN)
      this.infoRow('规格类型', this.device.spec_type.length > 0 ? this.device.spec_type : UNKNOWN)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E2E8F0' })
  }

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor('#64748B')
        .width(72)
      Text(value)
        .fontSize(13)
        .fontColor('#0F172A')
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  diagOverlay() {
    Stack() {
      Column() {
        Row() {
          Text('设备诊断报告')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor('#0F172A')
          Blank()
          Button('复制')
            .fontSize(13)
            .fontColor('#0F172A')
            .backgroundColor('#E2E8F0')
            .height(32)
            .margin({ right: 8 })
            .onClick(() => {
              this.copyDiagnostics();
            })
          Button('关闭')
            .fontSize(13)
            .fontColor('#0F172A')
            .backgroundColor('#E2E8F0')
            .height(32)
            .onClick(() => {
              this.showDiag = false;
            })
        }
        .width('100%')
        .padding({ bottom: 10 })

        Text('仅包含白名单字段（不含登录凭据、did、设备名称与媒体地址）')
          .fontSize(12)
          .fontColor('#94A3B8')
          .width('100%')
          .padding({ bottom: 8 })

        Scroll() {
          Text(this.diagText)
            .fontSize(11)
            .fontColor('#334155')
            .fontFamily('monospace')
            .width('100%')
            .copyOption(CopyOptions.LocalDevice)
        }
        .layoutWeight(1)
        .width('100%')
        .padding(10)
        .backgroundColor('#F8FAFC')
        .borderRadius(10)
      }
      .width('92%')
      .height('80%')
      .padding(16)
      .backgroundColor('#FFFFFF')
      .borderRadius(18)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#990F172A')
    .onClick(() => {
      this.showDiag = false;
    })
  }

  // ---------- build ----------

  build() {
    Stack() {
      Column() {
        this.headerBar()

        if (this.loading) {
          Column({ space: 12 }) {
            LoadingProgress()
              .width(40)
              .height(40)
              .color('#00A870')
            Text('正在读取设备规格与状态…')
              .fontSize(13)
              .fontColor('#64748B')
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else if (this.errorText.length > 0) {
          Column({ space: 14 }) {
            Text(this.errorText)
              .fontSize(14)
              .fontColor('#DC2626')
              .textAlign(TextAlign.Center)
              .padding({ left: 24, right: 24 })
            Button('重试')
              .fontSize(14)
              .backgroundColor('#00A870')
              .onClick(() => {
                this.loadSpec();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 12 }) {
              if (!this.device.online) {
                Text('设备当前离线，控制不可用；以下为最近一次同步的信息。')
                  .fontSize(12)
                  .fontColor('#B45309')
                  .padding(10)
                  .width('100%')
                  .backgroundColor('#FEF3C7')
                  .borderRadius(12)
              }

              if (this.isPanelParent()) {
                this.channelCard()
              }

              if (this.powerProp() !== null) {
                this.powerCard()
              }

              if (isLight(this.device) && (this.brightnessProp() !== null || this.tempProp() !== null ||
                this.colorProp() !== null)) {
                this.lightCard()
              }

              if (isSpeaker(this.device)) {
                this.speakerCard()
              }

              if (this.category() === 'sensor' && metricProps(this.props).length > 0) {
                this.sectionTitle('实时读数')
                this.metricCard()
              }

              if (this.category() === 'camera') {
                this.cameraCard()
              }

              if (this.genericProps().length > 0) {
                this.sectionTitle('设备属性')
                this.genericPropsCard()
              }

              this.sectionTitle('设备信息')
              this.infoCard()

              Button('生成诊断报告')
                .fontSize(14)
                .fontColor('#0F172A')
                .backgroundColor('#E2E8F0')
                .height(42)
                .width('100%')
                .onClick(() => {
                  this.openDiagnostics();
                })

              this.statusBanner()
            }
            .width('100%')
            .constraintSize({ minHeight: '100%' })
            .padding({ left: 14, right: 14, top: 4, bottom: 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
        }
      }
      .width('100%')
      .height('100%')

      if (this.showDiag) {
        this.diagOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8FAFC')
  }
}
