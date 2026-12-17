import { common } from '@kit.AbilityKit';
import { MijiaClient } from '../core/MijiaClient';
import { DemoMijiaClient } from '../core/DemoClient';
import { loginModeForDevice } from '../core/DeviceProfile';
import { LoginView } from '../views/LoginView';
import { QrLoginView } from '../views/QrLoginView';
import { HomeView } from '../views/HomeView';

@Entry
@Component
struct Index {
  @State phase: string = 'checking';
  @State loginMode: string = 'phone';
  private client: MijiaClient = new MijiaClient('', '');
  private demoClient: DemoMijiaClient = new DemoMijiaClient();

  aboutToAppear(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    this.client = new MijiaClient(ctx.filesDir, ctx.cacheDir);
    this.loginMode = loginModeForDevice();
    const hasAuth = this.client.loadAuth();
    this.phase = hasAuth ? 'home' : 'login';
  }

  onBackPress(): boolean {
    const canClose = AppStorage.get<boolean>('backCanClose') ?? false;
    if (canClose) {
      const tick = AppStorage.get<number>('backTick') ?? 0;
      AppStorage.setOrCreate<number>('backTick', tick + 1);
      return true;
    }
    return false;
  }

  build() {
    Stack() {
      if (this.phase === 'login') {
        if (this.loginMode === 'qr') {
          QrLoginView({
            client: this.client,
            onLoginSuccess: () => {
              this.phase = 'home';
            },
            onDemo: () => {
              this.phase = 'demo';
            },
          })
        } else {
          LoginView({
            client: this.client,
            onLoginSuccess: () => {
              this.phase = 'home';
            },
            onDemo: () => {
              this.phase = 'demo';
            },
          })
        }
      } else if (this.phase === 'home') {
        HomeView({
          client: this.client,
          isDemo: false,
          onLogout: () => {
            this.phase = 'login';
          },
        })
      } else if (this.phase === 'demo') {
        HomeView({
          client: this.demoClient,
          isDemo: true,
          onLogout: () => {
            this.phase = 'login';
          },
        })
      } else {
        Column() {
          LoadingProgress()
            .width(44)
            .height(44)
            .color('#00A870')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8FAFC')
  }
}
