// Native home page: homes / rooms / scenes tabs + responsive device grid + quick toggle + detail/settings/quick overlays.
import { promptAction } from '@kit.ArkUI';
import { MijiaClient } from '../core/MijiaClient';
import { DeviceInfo, SceneInfo } from '../core/Models';
import {
  deviceSubtitle,
  deviceTitle,
  isChildChannel,
  supportsCardPower,
} from '../core/DeviceControls';
import { buildCardSnapshot, publishCard } from '../core/CardBridge';
import { DeviceCardView } from './components/DeviceCardView';
import { SceneCardView } from './components/SceneCardView';
import { DeviceDetailView } from './DeviceDetailView';
import { QuickControlView } from './QuickControlView';
import { SettingsView } from './SettingsView';

const ALL_HOMES: string = '全部';
const ALL_ROOMS: string = '全屋';
const SCENE_TAB: string = '场景';
const UNKNOWN: string = '未知';
const POLL_INTERVAL_MS: number = 5000;
const METRICS_INTERVAL_MS: number = 300000;

@Component
export struct HomeView {
  client: MijiaClient = new MijiaClient('', '');
  isDemo: boolean = false;
  onLogout: () => void = () => {
  };

  @State loading: boolean = true;
  @State loadingText: string = '正在同步设备…';
  @State errorText: string = '';
  @State devices: DeviceInfo[] = [];
  @State scenes: SceneInfo[] = [];
  @State homes: string[] = [ALL_HOMES];
  @State rooms: string[] = [SCENE_TAB, ALL_ROOMS];
  @State currentHome: string = ALL_HOMES;
  @State currentRoom: string = ALL_ROOMS;
  @State powerStates: Map<string, boolean | null> = new Map<string, boolean | null>();
  @State metrics: Map<string, string> = new Map<string, string>();
  @State busyDids: Set<string> = new Set<string>();
  @State busyScenes: Set<string> = new Set<string>();
  @State gridCols: number = 2;
  @State refreshing: boolean = false;

  @State autoRefresh: boolean = true;
  @State showQuick: boolean = false;
  @State showSettings: boolean = false;
  @State selectedDevice: DeviceInfo | null = null;
  @State selectedChannels: DeviceInfo[] = [];

  @StorageLink('routeToQuick') @Watch('onRouteFlag') routeToQuick: boolean = false;
  @StorageLink('backTick') @Watch('onBackTick') backTick: number = 0;

  private pollTimer: number = -1;
  private statesLoading: boolean = false;
  private metricsTimer: number = -1;
  private lastCardKey: string = '';

  aboutToAppear(): void {
    this.loadAll();
    this.startMetricsTimer();
    if (this.routeToQuick) {
      this.routeToQuick = false;
      this.showQuick = true;
    }
    this.syncBackFlag();
  }

  aboutToDisappear(): void {
    AppStorage.setOrCreate<boolean>('backCanClose', false);
    this.stopPolling();
    if (this.metricsTimer >= 0) {
      clearInterval(this.metricsTimer);
      this.metricsTimer = -1;
    }
  }

  onRouteFlag(): void {
    if (this.routeToQuick) {
      this.routeToQuick = false;
      this.showQuick = true;
      this.syncBackFlag();
    }
  }

  onBackTick(): void {
    if (this.showSettings) {
      this.showSettings = false;
    } else if (this.showQuick) {
      this.showQuick = false;
    } else if (this.selectedDevice !== null) {
      this.selectedDevice = null;
      this.selectedChannels = [];
      this.refreshStates();
    }
    this.syncBackFlag();
  }

  private syncBackFlag(): void {
    AppStorage.setOrCreate<boolean>('backCanClose',
      this.showQuick || this.showSettings || this.selectedDevice !== null);
  }

  // ---------- data ----------

  private async loadAll(): Promise<void> {
    this.loading = true;
    this.errorText = '';
    this.loadingText = '正在同步设备…';
    try {
      const homes = await this.client.getHomes();
      const devices = await this.client.getDevices();
      const scenes = await this.client.getScenes();
      const homeNames: string[] = [ALL_HOMES];
      for (let i = 0; i < homes.length; i++) {
        const name = homes[i].name ?? UNKNOWN;
        if (homeNames.indexOf(name) < 0) {
          homeNames.push(name);
        }
      }
      this.homes = homeNames;
      this.devices = devices;
      this.scenes = scenes;
      if (this.homes.indexOf(this.currentHome) < 0) {
        this.currentHome = ALL_HOMES;
      }
      this.rebuildRooms();
      this.loading = false;
      this.startPolling();
      await this.refreshStates();
      await this.refreshMetrics();
      await this.syncCard();
    } catch (e) {
      const err = e as Error;
      this.loading = false;
      this.errorText = err.message.length > 0 ? err.message : '加载失败，请重试';
    }
  }

  private startPolling(): void {
    if (this.pollTimer >= 0 || !this.autoRefresh) {
      return;
    }
    this.pollTimer = setInterval(() => {
      this.refreshStates();
    }, POLL_INTERVAL_MS);
  }

  private stopPolling(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private startMetricsTimer(): void {
    if (this.metricsTimer >= 0) {
      return;
    }
    this.metricsTimer = setInterval(() => {
      this.refreshMetrics();
    }, METRICS_INTERVAL_MS);
  }

  private onAutoRefreshChange(value: boolean): void {
    this.autoRefresh = value;
    if (value) {
      this.startPolling();
      this.refreshStates();
    } else {
      this.stopPolling();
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
      await this.syncCard();
    } catch (e) {
      // keep previous states; next poll will retry
    } finally {
      this.statesLoading = false;
    }
  }

  private async refreshMetrics(): Promise<void> {
    try {
      const map = await this.client.readMetrics(this.devices);
      this.metrics = map;
    } catch (e) {
      // keep previous metrics
    }
  }

  private async syncCard(): Promise<void> {
    try {
      const snapshot = buildCardSnapshot(this.devices, this.powerStates, '');
      const key = JSON.stringify(snapshot.items) + `|${snapshot.onlineCount}/${snapshot.deviceCount}`;
      if (key === this.lastCardKey) {
        return;
      }
      this.lastCardKey = key;
      await publishCard(this.client.getFilesDir(), snapshot);
    } catch (e) {
      // card update is best effort
    }
  }

  private async manualRefresh(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    try {
      await this.loadAll();
      promptAction.showToast({ message: '已刷新', duration: 1200 });
    } finally {
      this.refreshing = false;
    }
  }

  private rebuildRooms(): void {
    const names: string[] = [SCENE_TAB, ALL_ROOMS];
    const seen = new Set<string>();
    for (let i = 0; i < this.devices.length; i++) {
      const d = this.devices[i];
      if (isChildChannel(d)) {
        continue;
      }
      if (this.currentHome !== ALL_HOMES && d.home_name !== this.currentHome) {
        continue;
      }
      if (d.room_name.length > 0 && d.room_name !== UNKNOWN && !seen.has(d.room_name)) {
        seen.add(d.room_name);
        names.push(d.room_name);
      }
    }
    this.rooms = names;
    if (names.indexOf(this.currentRoom) < 0) {
      this.currentRoom = ALL_ROOMS;
    }
  }

  private selectHome(home: string): void {
    if (this.currentHome === home) {
      return;
    }
    this.currentHome = home;
    this.currentRoom = ALL_ROOMS;
    this.rebuildRooms();
  }

  private selectRoom(room: string): void {
    this.currentRoom = room;
  }

  // ---------- derived ----------

  private visibleDevices(): DeviceInfo[] {
    const out: DeviceInfo[] = [];
    for (let i = 0; i < this.devices.length; i++) {
      const d = this.devices[i];
      if (isChildChannel(d)) {
        continue;
      }
      if (this.currentHome !== ALL_HOMES && d.home_name !== this.currentHome) {
        continue;
      }
      if (this.currentRoom !== ALL_ROOMS && d.room_name !== this.currentRoom) {
        continue;
      }
      out.push(d);
    }
    out.sort((a: DeviceInfo, b: DeviceInfo): number => {
      if (a.online !== b.online) {
        return a.online ? -1 : 1;
      }
      if (a.name !== b.name) {
        return a.name < b.name ? -1 : 1;
      }
      return 0;
    });
    return out;
  }

  private visibleScenes(): SceneInfo[] {
    const out: SceneInfo[] = [];
    for (let i = 0; i < this.scenes.length; i++) {
      const s = this.scenes[i];
      if (this.currentHome !== ALL_HOMES && s.home_name !== this.currentHome) {
        continue;
      }
      out.push(s);
    }
    return out;
  }

  private onlineCount(): number {
    const list = this.visibleDevices();
    let count = 0;
    for (let i = 0; i < list.length; i++) {
      if (list[i].online) {
        count++;
      }
    }
    return count;
  }

  private stateOf(did: string): boolean | null {
    const value = this.powerStates.get(did);
    return value === undefined ? null : value;
  }

  private metricOf(did: string): string | null {
    const value = this.metrics.get(did);
    return value === undefined ? null : value;
  }

  private subtitleFor(device: DeviceInfo): string {
    return deviceSubtitle(device, this.metricOf(device.did), this.powerStates);
  }

  private itemKey(device: DeviceInfo): string {
    const state = this.stateOf(device.did);
    const stateKey = state === null ? 'u' : (state ? '1' : '0');
    const busyKey = this.busyDids.has(device.did) ? 'b' : 'i';
    return `${device.did}|${device.online ? '1' : '0'}|${stateKey}|${busyKey}|${this.subtitleFor(device)}`;
  }

  private sceneKey(scene: SceneInfo): string {
    return `${scene.scene_id}|${this.busyScenes.has(scene.scene_id) ? 'b' : 'i'}`;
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
      cols = 6;
    } else if (width >= 980) {
      cols = 5;
    } else if (width >= 760) {
      cols = 4;
    } else if (width >= 540) {
      cols = 3;
    }
    if (cols !== this.gridCols) {
      this.gridCols = cols;
    }
  }

  private channelsFor(device: DeviceInfo): DeviceInfo[] {
    const out: DeviceInfo[] = [];
    for (let i = 0; i < device.switch_channels.length; i++) {
      const channelDid = device.switch_channels[i];
      for (let k = 0; k < this.devices.length; k++) {
        if (this.devices[k].did === channelDid) {
          out.push(this.devices[k]);
          break;
        }
      }
    }
    return out;
  }

  // ---------- actions ----------

  private openDetail(device: DeviceInfo): void {
    this.selectedChannels = this.channelsFor(device);
    this.selectedDevice = device;
    this.syncBackFlag();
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
        duration: 1800,
      });
      await this.syncCard();
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `操作失败：${err.message}`, duration: 2500 });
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
      promptAction.showToast({ message: `已执行场景「${scene.name}」`, duration: 1800 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `执行失败：${err.message}`, duration: 2500 });
    } finally {
      const idle = new Set<string>(this.busyScenes);
      idle.delete(scene.scene_id);
      this.busyScenes = idle;
    }
  }

  private logout(): void {
    if (!this.isDemo) {
      this.client.clearAuth();
    }
    this.onLogout();
  }

  // ---------- build ----------

  @Builder
  homeChip(home: string) {
    Text(home)
      .fontSize(13)
      .fontWeight(this.currentHome === home ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.currentHome === home ? '#FFFFFF' : '#475569')
      .backgroundColor(this.currentHome === home ? '#00A870' : '#E2E8F0')
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(16)
      .onClick(() => {
        this.selectHome(home);
      })
  }

  @Builder
  roomChip(room: string) {
    Text(room)
      .fontSize(13)
      .fontWeight(this.currentRoom === room ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.currentRoom === room ? '#0F172A' : '#64748B')
      .backgroundColor(this.currentRoom === room ? '#FFFFFF' : '#EEF2F6')
      .border({ width: 1, color: this.currentRoom === room ? '#CBD5E1' : '#EEF2F6' })
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(16)
      .onClick(() => {
        this.selectRoom(room);
      })
  }

  @Builder
  headerBar() {
    Row({ space: 6 }) {
      Column({ space: 2 }) {
        Text(this.isDemo ? '米家助手 · 预览' : '米家助手')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0F172A')
        if (this.currentHome !== ALL_HOMES) {
          Text(this.currentHome)
            .fontSize(12)
            .fontColor('#64748B')
        } else {
          Text(`${this.homes.length - 1} 个家庭`)
            .fontSize(12)
            .fontColor('#64748B')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button(this.refreshing ? '刷新中' : '刷新')
        .fontSize(12)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .height(32)
        .padding({ left: 10, right: 10 })
        .enabled(!this.refreshing)
        .onClick(() => {
          this.manualRefresh();
        })
      Button('快捷')
        .fontSize(12)
        .fontColor('#FFFFFF')
        .backgroundColor('#00A870')
        .height(32)
        .padding({ left: 10, right: 10 })
        .onClick(() => {
          this.showQuick = true;
          this.syncBackFlag();
        })
      Button('设置')
        .fontSize(12)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .height(32)
        .padding({ left: 10, right: 10 })
        .onClick(() => {
          this.showSettings = true;
          this.syncBackFlag();
        })
    }
    .width('100%')
    .padding({ left: 18, right: 14, top: 14, bottom: 8 })
  }

  @Builder
  loadingView() {
    Column({ space: 12 }) {
      LoadingProgress()
        .width(44)
        .height(44)
        .color('#00A870')
      Text(this.loadingText)
        .fontSize(14)
        .fontColor('#64748B')
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  errorView() {
    Column({ space: 14 }) {
      Text(this.errorText)
        .fontSize(15)
        .fontColor('#DC2626')
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 })
      Button('重新加载')
        .fontSize(14)
        .backgroundColor('#00A870')
        .onClick(() => {
          this.loadAll();
        })
      Button('重新登录')
        .fontSize(14)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .onClick(() => {
          this.logout();
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  homeContent() {
    Column() {
      // family selector
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.homes, (home: string) => {
            this.homeChip(home)
          }, (home: string) => home)
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(40)

      // summary
      Text(this.currentRoom === SCENE_TAB
        ? `共 ${this.visibleScenes().length} 个场景`
        : `共 ${this.visibleDevices().length} 台设备 · ${this.onlineCount()} 台在线`)
        .fontSize(12)
        .fontColor('#94A3B8')
        .width('100%')
        .padding({ left: 18, right: 18, top: 2, bottom: 2 })

      // room tabs
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.rooms, (room: string) => {
            this.roomChip(room)
          }, (room: string) => room)
        }
        .padding({ left: 16, right: 16 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(44)

      // content grid
      Column() {
        if (this.currentRoom === SCENE_TAB) {
          if (this.visibleScenes().length === 0) {
            Text('暂无场景，可在米家 APP「智能」中添加')
              .fontSize(14)
              .fontColor('#94A3B8')
              .width('100%')
              .textAlign(TextAlign.Center)
              .margin({ top: 48 })
          } else {
            Grid() {
              ForEach(this.visibleScenes(), (scene: SceneInfo) => {
                GridItem() {
                  SceneCardView({
                    name: scene.name,
                    homeName: scene.home_name,
                    busy: this.busyScenes.has(scene.scene_id),
                    onRun: () => {
                      this.executeScene(scene);
                    },
                  })
                }
              }, (scene: SceneInfo) => this.sceneKey(scene))
            }
            .columnsTemplate(this.gridTemplate())
            .columnsGap(8)
            .rowsGap(8)
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Off)
          }
        } else if (this.visibleDevices().length === 0) {
          Text('当前范围暂无设备')
            .fontSize(14)
            .fontColor('#94A3B8')
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 48 })
        } else {
          Grid() {
            ForEach(this.visibleDevices(), (device: DeviceInfo) => {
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
                    this.openDetail(device);
                  },
                })
              }
            }, (device: DeviceInfo) => this.itemKey(device))
          }
          .columnsTemplate(this.gridTemplate())
          .columnsGap(8)
          .rowsGap(8)
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
        }
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: 12 })
      .onAreaChange((oldValue: Area, newValue: Area) => {
        const width = Number(newValue.width);
        if (!Number.isNaN(width) && width > 0) {
          this.updateColumns(width);
        }
      })
    }
    .layoutWeight(1)
    .width('100%')
  }

  build() {
    Stack() {
      Column() {
        this.headerBar()

        if (this.loading) {
          this.loadingView()
        } else if (this.errorText.length > 0) {
          this.errorView()
        } else {
          this.homeContent()
        }
      }
      .width('100%')
      .height('100%')

      if (this.showQuick) {
        QuickControlView({
          client: this.client,
          onClose: () => {
            this.showQuick = false;
            this.syncBackFlag();
          },
          onOpenDevice: (device: DeviceInfo) => {
            this.showQuick = false;
            this.openDetail(device);
          },
        })
      }

      if (this.showSettings) {
        SettingsView({
          client: this.client,
          isDemo: this.isDemo,
          autoRefresh: this.autoRefresh,
          onAutoRefreshChange: (value: boolean) => {
            this.onAutoRefreshChange(value);
          },
          onLogout: () => {
            this.showSettings = false;
            this.logout();
          },
          onClose: () => {
            this.showSettings = false;
            this.syncBackFlag();
          },
        })
      }

      if (this.selectedDevice !== null) {
        DeviceDetailView({
          device: this.selectedDevice ?? new DeviceInfo(),
          channelDevices: this.selectedChannels,
          client: this.client,
          onClose: () => {
            this.selectedDevice = null;
            this.selectedChannels = [];
            this.syncBackFlag();
            // detail writes may have changed power state; refresh after returning
            this.refreshStates();
          },
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8FAFC')
  }
}
