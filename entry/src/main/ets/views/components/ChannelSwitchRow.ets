// One switch channel of a multi-gang panel (did "<parent>.sN"), with its own state and toggle.
import { promptAction } from '@kit.ArkUI';
import { MijiaClient } from '../../core/MijiaClient';
import { DeviceInfo, SpecProp } from '../../core/Models';
import { asBoolean, findOnProp } from '../../core/DeviceControls';

@Component
export struct ChannelSwitchRow {
  device: DeviceInfo = new DeviceInfo();
  client: MijiaClient = new MijiaClient('', '');
  @State loaded: boolean = false;
  @State powerProp: SpecProp | null = null;
  @State powerValue: boolean | null = null;
  @State busy: boolean = false;

  private hardwareDid: string = '';
  private timer: number = -1;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private async load(): Promise<void> {
    try {
      const view = await this.client.getDevicePropsView(this.device);
      this.hardwareDid = view.hardwareDid;
      this.powerProp = findOnProp(view.props);
      await this.refresh();
      if (this.timer < 0) {
        this.timer = setInterval(() => {
          this.refresh();
        }, 5000);
      }
    } catch (e) {
      this.loaded = true;
    }
  }

  private async refresh(): Promise<void> {
    const prop = this.powerProp;
    if (prop === null || this.busy || !this.device.online) {
      this.loaded = true;
      return;
    }
    try {
      const map = await this.client.readProps(this.hardwareDid, [prop]);
      const key = `${prop.siid}.${prop.piid}`;
      const value = map.get(key);
      this.powerValue = map.has(key) ? asBoolean(value ?? null) : null;
    } catch (e) {
      // keep previous value
    } finally {
      this.loaded = true;
    }
  }

  private async setPower(next: boolean): Promise<void> {
    const prop = this.powerProp;
    if (prop === null || this.busy || !this.device.online) {
      return;
    }
    if (next === this.powerValue) {
      return;
    }
    this.busy = true;
    try {
      await this.client.writeProp(this.hardwareDid, prop.siid, prop.piid, next);
      this.powerValue = next;
      promptAction.showToast({
        message: `${next ? '已打开' : '已关闭'}「${this.device.name}」`,
        duration: 1500,
      });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `操作失败：${err.message}`, duration: 2200 });
      this.refresh();
    } finally {
      this.busy = false;
    }
  }

  build() {
    Row() {
      Column({ space: 3 }) {
        Text(this.device.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.device.online ? '#0F172A' : '#94A3B8')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(!this.device.online ? '离线' : (this.powerValue === null ? '状态待确认' : (this.powerValue ? '已开启' : '已关闭')))
          .fontSize(12)
          .fontColor(this.powerValue === true ? '#00A870' : '#64748B')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.busy) {
        LoadingProgress()
          .width(24)
          .height(24)
          .color('#00A870')
      } else {
        Toggle({ type: ToggleType.Switch, isOn: this.powerValue === true })
          .selectedColor('#00CC92')
          .enabled(this.device.online && this.powerProp !== null)
          .onChange((isOn: boolean) => {
            this.setPower(isOn);
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: 12, bottom: 12 })
    .backgroundColor('#FFFFFF')
    .borderRadius(14)
    .border({ width: 1, color: '#E2E8F0' })
  }
}
