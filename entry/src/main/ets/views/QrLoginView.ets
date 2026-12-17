// Native QR code login page for tablet / PC (2in1).
// Displays the login URL from account.xiaomi.com as a QR code on ArkUI Canvas and long-polls until scanned.
import BuildProfile from 'BuildProfile';
import { MijiaClient } from '../core/MijiaClient';
import { QrMatrix, makeQrMatrix } from '../core/QrCode';


@Component
export struct QrLoginView {
  client: MijiaClient = new MijiaClient('', '');
  onLoginSuccess: () => void = () => {
  };
  onDemo: () => void = () => {
  };

  @State loading: boolean = true;
  @State statusText: string = '正在获取二维码…';
  @State errorText: string = '';
  @State expired: boolean = false;
  @State waiting: boolean = false;
  @State versionText: string = '';
  @State qrSize: number = 280;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;
  private matrix: QrMatrix | null = null;
  private generation: number = 0;
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.start();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.generation++;
  }

  private async start(): Promise<void> {
    this.generation++;
    const gen = this.generation;
    this.loading = true;
    this.errorText = '';
    this.expired = false;
    this.waiting = false;
    this.statusText = '正在获取二维码…';
    this.matrix = null;
    try {
      const ticket = await this.client.qrBegin();
      if (this.disposed || gen !== this.generation) {
        return;
      }
      try {
        const matrix = makeQrMatrix(ticket.loginUrl);
        this.matrix = matrix;
        this.versionText = `QR v${matrix.version} · ${matrix.size}×${matrix.size}`;
      } catch (e) {
        const err = e as Error;
        this.loading = false;
        this.errorText = `生成二维码失败：${err.message}`;
        this.statusText = '';
        return;
      }
      this.loading = false;
      this.waiting = true;
      this.statusText = '请用米家 APP 扫一扫上方二维码';
      this.drawQr();
      this.waitForScan(ticket.lp, gen);
    } catch (e) {
      if (this.disposed || gen !== this.generation) {
        return;
      }
      const err = e as Error;
      this.loading = false;
      this.waiting = false;
      this.expired = true;
      this.errorText = err.message.length > 0 ? err.message : '获取二维码失败，请重试';
      this.statusText = '二维码获取失败';
    }
  }

  private async waitForScan(lp: string, gen: number): Promise<void> {
    try {
      await this.client.qrComplete(lp, 115000);
      if (this.disposed || gen !== this.generation) {
        return;
      }
      this.statusText = '登录成功';
      this.waiting = false;
      this.onLoginSuccess();
    } catch (e) {
      if (this.disposed || gen !== this.generation) {
        return;
      }
      const err = e as Error;
      this.waiting = false;
      this.expired = true;
      this.errorText = err.message.length > 0 ? err.message : '二维码已失效，请刷新';
      this.statusText = '二维码已失效';
    }
  }

  private drawQr(): void {
    const matrix = this.matrix;
    if (!this.canvasReady || matrix === null) {
      return;
    }
    const canvasSize = this.qrSize;
    const total = matrix.size + 8;
    const cell = canvasSize / total;
    const ctx = this.ctx;
    ctx.fillStyle = '#FFFFFF';
    ctx.fillRect(0, 0, canvasSize, canvasSize);
    ctx.fillStyle = '#0F172A';
    for (let y = 0; y < matrix.size; y++) {
      const row = matrix.modules[y];
      for (let x = 0; x < matrix.size; x++) {
        if (row[x]) {
          ctx.fillRect((x + 4) * cell, (y + 4) * cell, cell + 0.4, cell + 0.4);
        }
      }
    }
  }

  @Builder
  headerBar() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text('扫码登录')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0F172A')
        Text('平板 / PC · 用米家 APP 扫一扫')
          .fontSize(12)
          .fontColor('#64748B')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (BuildProfile.DEBUG) {
        Button('预览界面')
          .fontSize(12)
          .fontColor('#0F172A')
          .backgroundColor('#E2E8F0')
          .height(34)
          .margin({ right: 6 })
          .onClick(() => {
            this.onDemo();
          })
      }
      Button('刷新')
        .fontSize(13)
        .fontColor('#0F172A')
        .backgroundColor('#E2E8F0')
        .height(34)
        .enabled(!this.loading)
        .onClick(() => {
          this.start();
        })
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 14, bottom: 10 })
  }

  build() {
    Column() {
      this.headerBar()

      Scroll() {
        Row() {
          Column({ space: 14 }) {
          Stack() {
            Column() {
              Canvas(this.ctx)
                .width(this.qrSize)
                .height(this.qrSize)
                .backgroundColor('#FFFFFF')
                .onReady(() => {
                  this.canvasReady = true;
                  this.drawQr();
                })
            }
            .width(this.qrSize + 24)
            .height(this.qrSize + 24)
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#FFFFFF')
            .borderRadius(18)
            .border({ width: 1, color: '#E2E8F0' })

            if (this.loading) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(40)
                  .height(40)
                  .color('#00A870')
                Text('正在获取二维码…')
                  .fontSize(13)
                  .fontColor('#64748B')
              }
              .width(this.qrSize + 24)
              .height(this.qrSize + 24)
              .justifyContent(FlexAlign.Center)
              .backgroundColor('#F2FFFFFF')
              .borderRadius(18)
            }

            if (this.expired && !this.loading) {
              Column({ space: 10 }) {
                Text('二维码已失效')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#0F172A')
                Button('刷新二维码')
                  .fontSize(14)
                  .fontColor('#FFFFFF')
                  .backgroundColor('#00A870')
                  .height(38)
                  .onClick(() => {
                    this.start();
                  })
              }
              .width(this.qrSize + 24)
              .height(this.qrSize + 24)
              .justifyContent(FlexAlign.Center)
              .backgroundColor('#F2FFFFFF')
              .borderRadius(18)
            }
          }

          if (this.statusText.length > 0) {
            Row({ space: 8 }) {
              if (this.waiting) {
                LoadingProgress()
                  .width(18)
                  .height(18)
                  .color('#00A870')
              }
              Text(this.statusText)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.expired ? '#B45309' : '#0F172A')
            }
            .justifyContent(FlexAlign.Center)
          }

          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(13)
              .fontColor('#DC2626')
              .textAlign(TextAlign.Center)
              .padding({ left: 24, right: 24 })
          }

          Column({ space: 6 }) {
            Text('登录步骤')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#64748B')
              .width('100%')
            Text('1. 打开手机上的米家 APP，点右上角「扫一扫」')
              .fontSize(13)
              .fontColor('#475569')
              .width('100%')
            Text('2. 扫描上方二维码，并在手机上确认登录')
              .fontSize(13)
              .fontColor('#475569')
              .width('100%')
            Text('3. 二维码约 2 分钟有效，过期后点「刷新二维码」')
              .fontSize(13)
              .fontColor('#475569')
              .width('100%')
            Text('登录由小米官方账号服务完成，App 不接触账号密码；登录态仅保存在本机。')
              .fontSize(12)
              .fontColor('#94A3B8')
              .width('100%')
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(16)
          .backgroundColor('#FFFFFF')
          .borderRadius(16)
          .border({ width: 1, color: '#E2E8F0' })
          .margin({ top: 4 })

          if (BuildProfile.DEBUG && this.versionText.length > 0) {
            Text(this.versionText)
              .fontSize(11)
              .fontColor('#94A3B8')
          }
          }
          .width('100%')
          .constraintSize({ maxWidth: 560 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ left: 14, right: 14, top: 8, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .onAreaChange((oldValue: Area, newValue: Area) => {
        const width = Number(newValue.width);
        const target = width >= 600 ? 320 : 280;
        if (!Number.isNaN(width) && width > 0 && target !== this.qrSize) {
          this.qrSize = target;
          setTimeout(() => {
            this.drawQr();
          }, 60);
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8FAFC')
  }
}
