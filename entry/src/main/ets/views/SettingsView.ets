// Settings page (native): account summary, refresh preference, about, logout.
import BuildProfile from 'BuildProfile';
import { MijiaClient } from '../core/MijiaClient';
import { isPhoneFormFactor } from '../core/DeviceProfile';

@Component
export struct SettingsView {
  client: MijiaClient = new MijiaClient('', '');
  @Prop isDemo: boolean = false;
  @Prop autoRefresh: boolean = true;
  onAutoRefreshChange: (value: boolean) => void = () => {
  };
  onLogout: () => void = () => {
  };
  onClose: () => void = () => {
  };

  private maskedUserId(): string {
    const auth = this.client.auth;
    if (auth === null) {
      return '未登录';
    }
    const uid = auth.userId;
    if (uid.length <= 4) {
      return `账号 ${uid}`;
    }
    return `账号 ${uid.substring(0, 2)}****${uid.substring(uid.length - 2)}`;
  }

  private expiryText(): string {
    const auth = this.client.auth;
    if (auth === null || auth.expireTime <= 0) {
      return '—';
    }
    const d = new Date(auth.expireTime);
    return `${d.getFullYear()}-${this.pad(d.getMonth() + 1)}-${this.pad(d.getDate())}`;
  }

  private pad(n: number): string {
    return n < 10 ? `0${n}` : `${n}`;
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
      Text('设置')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor('#0F172A')
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 8 })
  }

  @Builder
  label(text: string) {
    Text(text)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor('#64748B')
      .width('100%')
      .padding({ left: 4, top: 6, bottom: 2 })
  }

  @Builder
  row(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontColor('#64748B')
        .width(96)
      Text(value)
        .fontSize(14)
        .fontColor('#0F172A')
        .layoutWeight(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
  }

  build() {
    Column() {
      this.headerBar()

      Scroll() {
        Column({ space: 12 }) {
          this.label('账号')
          Column() {
            if (this.isDemo) {
              Row({ space: 8 }) {
                Text('离线预览')
                  .fontSize(12)
                  .fontColor('#B45309')
                  .backgroundColor('#FEF3C7')
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(8)
                Text('当前使用示例数据，不会访问小米云端')
                  .fontSize(13)
                  .fontColor('#0F172A')
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
            } else {
              this.row('登录账号', this.maskedUserId())
              this.row('令牌到期', this.expiryText())
              this.row('登录方式', isPhoneFormFactor() ? '小米官方网页（手机号）' : '米家 APP 扫码登录')
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .backgroundColor('#FFFFFF')
          .borderRadius(16)
          .border({ width: 1, color: '#E2E8F0' })

          this.label('偏好')
          Column() {
            Row() {
              Column({ space: 2 }) {
                Text('自动刷新设备状态')
                  .fontSize(14)
                  .fontColor('#0F172A')
                Text('每 5 秒批量读取在线设备的开关状态')
                  .fontSize(12)
                  .fontColor('#64748B')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.autoRefresh })
                .selectedColor('#00CC92')
                .onChange((isOn: boolean) => {
                  this.onAutoRefreshChange(isOn);
                })
            }
            .width('100%')
            .padding({ top: 10, bottom: 10 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
          .backgroundColor('#FFFFFF')
          .borderRadius(16)
          .border({ width: 1, color: '#E2E8F0' })

          this.label('关于')
          Column() {
            this.row('应用版本', BuildProfile.VERSION_NAME)
            this.row('构建类型', BuildProfile.BUILD_MODE_NAME)
            this.row('包名', BuildProfile.BUNDLE_NAME)
            this.row('设备形态', '手机 / 平板 / PC / 折叠屏')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .backgroundColor('#FFFFFF')
          .borderRadius(16)
          .border({ width: 1, color: '#E2E8F0' })

          this.label('数据与隐私')
          Column({ space: 6 }) {
            Text('• 登录在小米官方页面完成，App 不读取、不保存密码与验证码')
              .fontSize(13)
              .fontColor('#475569')
              .width('100%')
            Text('• 登录态只保存在本机应用沙箱的 auth.json，不经过任何自建服务器')
              .fontSize(13)
              .fontColor('#475569')
              .width('100%')
            Text('• 所有设备控制请求直连小米云网关')
              .fontSize(13)
              .fontColor('#475569')
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor('#FFFFFF')
          .borderRadius(16)
          .border({ width: 1, color: '#E2E8F0' })

          if (this.isDemo) {
            Button('退出预览')
              .fontSize(15)
              .fontColor('#DC2626')
              .backgroundColor('#FEE2E2')
              .height(46)
              .width('100%')
              .margin({ top: 8 })
              .onClick(() => {
                this.onLogout();
              })
          } else {
            Button('退出登录')
              .fontSize(15)
              .fontColor('#DC2626')
              .backgroundColor('#FEE2E2')
              .height(46)
              .width('100%')
              .margin({ top: 8 })
              .onClick(() => {
                this.onLogout();
              })
            Text('退出后会清除本机保存的登录态，下次需重新在小米官方页面登录。')
              .fontSize(12)
              .fontColor('#94A3B8')
              .width('100%')
              .padding({ left: 4, right: 4 })
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 4, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8FAFC')
  }
}
