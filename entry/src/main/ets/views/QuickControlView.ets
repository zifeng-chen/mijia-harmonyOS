// Quick control page (native) — the HarmonyOS replacement for MijiaDeck's tray quick window.
// Top: Xiaomi speaker text command bar. Below: quick devices grid + manual scenes.
import { promptAction } from '@kit.ArkUI';
import { MijiaClient } from '../core/MijiaClient';
import { DeviceInfo, SceneInfo, SpecAction } from '../core/Models';
import {
  asBoolean,
  deviceSubtitle,
  deviceTitle,
  findActionByName,
  findOnProp,
  isSpeaker,
  supportsCardPower,
  trayEligible,
} from '../core/DeviceControls';
import { DeviceCardView } from './components/DeviceCardView';
import { SceneCardView } from './components/SceneCardView';

const POLL_INTERVAL_MS: number = 5000;

@Component
export struct QuickControlView {
  client: MijiaClient = new MijiaClient('', '');
  onClose: () => void = () => {
  };
  onOpenDevice: (device: DeviceInfo) => void = () => {
  };

  @State loading: boolean = true;
  @State errorText: string = '';
  @State devices: DeviceInfo[] = [];
  @State scenes: SceneInfo[] = [];
  @State powerStates: Map<string, boolean | null> = new Map<string, boolean | null>();
  @State busyDids: Set<string> = new Set<string>();
  @State busyScenes: Set<string> = new Set<string>();
  @State gridCols: number = 2;
  @State speakerText: string = '';
  @State sending: boolean = false;
  @State lastCommand: string = '';
  @State speakerHardwareDid: string = '';
  @State speakerAction: SpecAction | null = null;

  private pollTimer: number = -1;
  private statesLoading: boolean = false;

  aboutToAppear(): void {
    this.loadAll();
  }

  aboutToDisappear(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private async loadAll(): Promise<void> {
    this.loading = true;
    this.errorText = '';
    try {
      const devices = await this.client.getDevices();
      const scenes = await this.client.getScenes();
      this.devices = devices;
      this.scenes = scenes;
      await this.prepareSpeaker();
      this.loading = false;
      await this.refreshStates();
      this.startPolling();
    } catch (e) {
      const err = e as Error;
      this.loading = false;
      this.errorText = err.message.length > 0 ? err.message : '加载失败，请重试';
    }
  }

  private startPolling(): void {
    if (this.pollTimer >= 0) {
      return;
    }
    this.pollTimer = setInterval(() => {
      this.refreshStates();
    }, POLL_INTERVAL_MS);
  }

  private async prepareSpeaker(): Promise<void> {
    let speaker: DeviceInfo | null = null;
    for (let i = 0; i < this.devices.length; i++) {
      const d = this.devices[i];
      if (d.online && isSpeaker(d)) {
        speaker = d;
        break;
      }
    }
    if (speaker === null) {
      this.speakerHardwareDid = '';
      this.speakerAction = null;
      return;
    }
    try {
      const view = await this.client.getDevicePropsView(speaker);
      this.speakerHardwareDid = view.hardwareDid;
      this.speakerAction = findActionByName(view.actions, 'execute-text-directive');
    } catch (e) {
      this.speakerHardwareDid = '';
      this.speakerAction = null;
    }
  }

  private async refreshStates(): Promise<void> {
    if (this.statesLoading) {
      return;
    }
    const targets: DeviceInfo[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      const d = this.devices[i];
      if (d.online && supportsCardPower(d)) {
        targets.push(d);
      }
    }
    if (targets.length === 0) {
      return;
    }
    this.statesLoading = true;
    try {
      const states = await this.client.readPowerStates(targets);
      const merged = new Map<string, boolean | null>(this.powerStates);
      states.forEach((value: boolean | null, key: string) => {
        merged.set(key, value);
      });
      this.powerStates = merged;
    } catch (e) {
      // next poll retries
    } finally {
      this.statesLoading = false;
    }
  }

  private quickDevices(): DeviceInfo[] {
    const out: DeviceInfo[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      const d = this.devices[i];
      // Child switch channels are controlled inside their panel card, not standalone.
      if (/\.s[0-9]+$/.test(d.did)) {
        continue;
      }
      if (trayEligible(d)) {
        out.push(d);
      }
    }
    return out;
  }

  private stateOf(did: string): boolean | null {
    const v = this.powerStates.get(did);
    return v === undefined ? null : v;
  }

  private subtitleFor(device: DeviceInfo): string {
    return deviceSubtitle(device, null, this.powerStates);
  }

  private itemKey(device: DeviceInfo): string {
    const state = this.stateOf(device.did);
    const stateKey = state === null ? 'u' : (state ? '1' : '0');
    const busyKey = this.busyDids.has(device.did) ? 'b' : 'i';
    return `${device.did}|${device.online ? '1' : '0'}|${stateKey}|${busyKey}|${this.subtitleFor(device)}`;
  }

  private gridTemplate(): string {
    let template = '';
    for (let i = 0; i < this.gridCols; i++) {
      template += '1fr ';
    }
    return template.trim();
  }

  private updateColumns(width: number): void {
    let cols = 2;
    if (width >= 1280) {
      cols = 5;
    } else if (width >= 980) {
      cols = 4;
    } else if (width >= 720) {
      cols = 3;
    }
    if (cols !== this.gridCols) {
      this.gridCols = cols;
    }
  }

  private async toggleDevice(device: DeviceInfo): Promise<void> {
    if (this.busyDids.has(device.did) || !device.online) {
      return;
    }
    const busy = new Set<string>(this.busyDids);
    busy.add(device.did);
    this.busyDids = busy;
    try {
      const next = await this.client.togglePower(device);
      const merged = new Map<string, boolean | null>(this.powerStates);
      merged.set(device.did, next);
      this.powerStates = merged;
      promptAction.showToast({
        message: `${next ? '已打开' : '已关闭'}「${device.name}」`,
        duration: 1600,
      });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `操作失败：${err.message}`, duration: 2200 });
    } finally {
      const idle = new Set<string>(this.busyDids);
      idle.delete(device.did);
      this.busyDids = idle;
    }
  }

  private async executeScene(scene: SceneInfo): Promise<void> {
    if (this.busyScenes.has(scene.scene_id)) {
      return;
    }
    const busy = new Set<string>(this.busyScenes);
    busy.add(scene.scene_id);
    this.busyScenes = busy;
    try {
      await this.client.runScene(scene);
      promptAction.showToast({ message: `已执行场景「${scene.name}」`, duration: 1600 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `执行失败：${err.message}`, duration: 2200 });
    } finally {
      const idle = new Set<string>(this.busyScenes);
      idle.delete(scene.scene_id);
      this.busyScenes = idle;
    }
  }

  private async sendCommand(): Promise<void> {
    const text = this.speakerText.trim();
    const action = this.speakerAction;
    if (text.length === 0 || action === null || this.sending) {
      return;
    }
    this.sending = true;
    try {
      const input: Object[] = [text, 0];
      await this.client.runAction(this.speakerHardwareDid, action.siid, action.aiid, input);
      this.lastCommand = `已告诉小爱同学：${text}`;
      this.speakerText = '';
      promptAction.showToast({ message: this.lastCommand, duration: 1800 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `发送失败：${err.message}`, duration: 2200 });
    } finally {
      this.sending = false;
    }
  }

  private speakerName(): string {
    for (let i = 0; i < this.devices.length; i++) {
      if (this.devices[i].online && isSpeaker(this.devices[i])) {
        return this.devices[i].name;
      }
    }
    return '';
  }

  private speakerReady(): boolean {
    return this.speakerAction !== null && this.speakerHardwareDid.length > 0;
  }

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
        Text('快捷控制')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0F172A')
        Text('设备开关 · 场景 · 小爱指令')
          .fontSize(12)
          .fontColor('#64748B')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button('刷新')
        .fontSize(13)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .height(34)
        .onClick(() => {
          this.loadAll();
        })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 8 })
  }

  @Builder
  voiceBar() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('小爱同学')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#0F172A')
        Text(this.speakerReady() ? this.speakerName() : '无在线音箱')
          .fontSize(12)
          .fontColor('#64748B')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')

      Row({ space: 8 }) {
        TextInput({ text: this.speakerText, placeholder: '对小爱同学说，例如：打开客厅灯' })
          .fontSize(14)
          .layoutWeight(1)
          .height(42)
          .backgroundColor('#F8FAFC')
          .borderRadius(10)
          .enabled(this.speakerReady() && !this.sending)
          .onChange((value: string) => {
            this.speakerText = value;
          })
        Button(this.sending ? '发送中' : '发送')
          .fontSize(14)
          .fontColor('#FFFFFF')
          .backgroundColor('#00A870')
          .height(42)
          .enabled(this.speakerReady() && !this.sending && this.speakerText.trim().length > 0)
          .onClick(() => {
            this.sendCommand();
          })
      }
      .width('100%')

      if (this.lastCommand.length > 0) {
        Text(this.lastCommand)
          .fontSize(12)
          .fontColor('#00A870')
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E2E8F0' })
  }

  build() {
    Column() {
      this.headerBar()

      if (this.loading) {
        Column({ space: 12 }) {
          LoadingProgress()
            .width(40)
            .height(40)
            .color('#00A870')
          Text('正在同步快捷设备…')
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
          Button('重新加载')
            .fontSize(14)
            .backgroundColor('#00A870')
            .onClick(() => {
              this.loadAll();
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 12 }) {
            this.voiceBar()

            Text(`常用设备 · ${this.quickDevices().length}`)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#64748B')
              .width('100%')
              .padding({ left: 4 })

            if (this.quickDevices().length === 0) {
              Text('暂无可快捷控制的设备')
                .fontSize(13)
                .fontColor('#94A3B8')
                .width('100%')
                .textAlign(TextAlign.Center)
                .margin({ top: 12, bottom: 12 })
            } else {
              Grid() {
                ForEach(this.quickDevices(), (device: DeviceInfo) => {
                  GridItem() {
                    DeviceCardView({
                      name: deviceTitle(device),
                      subtitle: this.subtitleFor(device),
                      online: device.online,
                      showPower: supportsCardPower(device),
                      hasState: this.stateOf(device.did) !== null,
                      powerState: this.stateOf(device.did) === true,
                      busy: this.busyDids.has(device.did),
                      onToggle: () => {
                        this.toggleDevice(device);
                      },
                      onOpen: () => {
                        this.onOpenDevice(device);
                      },
                    })
                  }
                }, (device: DeviceInfo) => this.itemKey(device))
              }
              .columnsTemplate(this.gridTemplate())
              .columnsGap(8)
              .rowsGap(8)
              .width('100%')
              .height(Math.ceil(this.quickDevices().length / this.gridCols) * 96)
              .scrollBar(BarState.Off)
              .onAreaChange((oldValue: Area, newValue: Area) => {
                const width = Number(newValue.width);
                if (!Number.isNaN(width) && width > 0) {
                  this.updateColumns(width);
                }
              })
            }

            if (this.scenes.length > 0) {
              Text(`场景 · ${this.scenes.length}`)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#64748B')
                .width('100%')
                .padding({ left: 4, top: 4 })

              ForEach(this.scenes, (scene: SceneInfo) => {
                SceneCardView({
                  name: scene.name,
                  homeName: scene.home_name,
                  busy: this.busyScenes.has(scene.scene_id),
                  onRun: () => {
                    this.executeScene(scene);
                  },
                })
              }, (scene: SceneInfo) => `${scene.scene_id}|${this.busyScenes.has(scene.scene_id) ? 'b' : 'i'}`)
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 4, bottom: 24 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8FAFC')
  }
}
