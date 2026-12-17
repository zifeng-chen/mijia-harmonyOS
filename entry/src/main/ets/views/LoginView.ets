// Login page: the ONLY WebView in the app — hosts the official Xiaomi account login page.
// After login lands on sts.api.mijia.tech, cookies are exchanged for ssecurity + serviceToken.
import { webview } from '@kit.ArkWeb';
import BuildProfile from 'BuildProfile';
import { MijiaClient } from '../core/MijiaClient';

const LOGIN_URL: string = 'https://account.xiaomi.com/pass/serviceLogin?sid=mijia&_locale=zh_CN';
const STS_PREFIX: string = 'https://sts.api.mijia.tech/mijia/sts';

@Component
export struct LoginView {
  client: MijiaClient = new MijiaClient('', '');
  onLoginSuccess: () => void = () => {
  };
  onDemo: () => void = () => {
  };

  controller: webview.WebviewController = new webview.WebviewController();
  @State statusText: string = '正在打开小米账号官方登录页…';
  @State busy: boolean = false;
  @State errorText: string = '';
  @State lastStsUrl: string = '';

  private absorbCookies(raw: string, map: Map<string, string>): void {
    if (raw.length === 0) {
      return;
    }
    const parts = raw.split(';');
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i].trim();
      const idx = part.indexOf('=');
      if (idx > 0) {
        const name = part.substring(0, idx).trim();
        const value = part.substring(idx + 1).trim();
        if (name.length > 0 && !map.has(name)) {
          map.set(name, value);
        }
      }
    }
  }

  private async collectCookies(): Promise<Map<string, string>> {
    const map = new Map<string, string>();
    const urls: string[] = [
      'https://account.xiaomi.com/',
      'https://sts.api.mijia.tech/',
      'https://api.mijia.tech/',
    ];
    for (let i = 0; i < urls.length; i++) {
      try {
        const raw = await webview.WebCookieManager.fetchCookie(urls[i]);
        this.absorbCookies(raw, map);
      } catch (e) {
        // ignore per-url failure
      }
    }
    return map;
  }

  private async readUserAgent(): Promise<string> {
    try {
      const raw = await this.controller.runJavaScript('navigator.userAgent');
      if (typeof raw === 'string') {
        let ua = raw as string;
        if (ua.startsWith('"') && ua.endsWith('"')) {
          try {
            ua = JSON.parse(ua) as string;
          } catch (e) {
            // keep raw
          }
        }
        return ua;
      }
    } catch (e) {
      // fall through to default UA
    }
    return '';
  }

  private async handlePage(url: string): Promise<void> {
    if (this.busy) {
      return;
    }
    if (!url.startsWith(STS_PREFIX)) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.lastStsUrl = url;
    this.statusText = '登录成功，正在获取米家授权…';
    try {
      const cookies = await this.collectCookies();
      const ua = await this.readUserAgent();
      await this.client.exchangeWebCookies(cookies, ua);
      this.statusText = '登录完成';
      this.onLoginSuccess();
    } catch (e) {
      const err = e as Error;
      this.errorText = err.message.length > 0 ? err.message : '登录失败，请重试';
      this.statusText = '登录失败';
      this.busy = false;
    }
  }

  build() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('登录米家账号')
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor('#0F172A')
          Text('手机号登录 · 小米官方页面')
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
            .margin({ right: 8 })
            .onClick(() => {
              this.onDemo();
            })
        }
        Button('重载')
          .fontSize(13)
          .fontColor('#0F172A')
          .backgroundColor('#E2E8F0')
          .height(34)
          .onClick(() => {
            this.controller.loadUrl(LOGIN_URL);
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 14, bottom: 10 })

      if (this.errorText.length > 0) {
        Column({ space: 6 }) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor('#DC2626')
            .width('100%')
            .copyOption(CopyOptions.LocalDevice)
          if (this.lastStsUrl.length > 0) {
            Button(this.busy ? '验证中…' : '重试验证登录状态')
              .fontSize(12)
              .fontColor('#0F172A')
              .backgroundColor('#E2E8F0')
              .height(32)
              .enabled(!this.busy)
              .onClick(() => {
                this.handlePage(this.lastStsUrl);
              })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 18, right: 18, bottom: 8 })
      }

      Stack() {
        Web({ src: LOGIN_URL, controller: this.controller })
          .width('100%')
          .height('100%')
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .fileAccess(false)
          .onPageEnd((event) => {
            const url = event.url;
            this.handlePage(url);
          })

        if (this.busy) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(40)
              .height(40)
              .color('#00A870')
            Text(this.statusText)
              .fontSize(14)
              .fontColor('#0F172A')
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor('#E6FFFFFF')
        }
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8FAFC')
  }
}
