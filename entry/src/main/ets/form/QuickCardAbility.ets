// FormExtensionAbility for the "米家助手 · 快捷控制" service card.
// Handles: add/update form, message events (refresh / toggle:<did>), removal and formId registry.
import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MijiaClient } from '../core/MijiaClient';
import { DeviceInfo } from '../core/Models';
import { supportsCardPower } from '../core/DeviceControls';
import {
  CardSnapshot,
  buildCardSnapshot,
  cardBindingData,
  readCardSnapshot,
  registerFormId,
  unregisterFormId,
  writeCardSnapshot,
} from '../core/CardBridge';

const DOMAIN: number = 0x0000;
const TAG: string = 'MijiaCard';

class CardMessage {
  action: string = '';
  did: string = '';
  message: string = '';
}

export default class QuickCardAbility extends FormExtensionAbility {
  private filesDir(): string {
    return this.context.filesDir;
  }

  private cacheDir(): string {
    return this.context.cacheDir;
  }

  private emptySnapshot(message: string): CardSnapshot {
    const snapshot = new CardSnapshot();
    snapshot.updatedAt = Date.now();
    snapshot.message = message;
    return snapshot;
  }

  private currentSnapshot(): CardSnapshot {
    const cached = readCardSnapshot(this.filesDir());
    if (cached !== null) {
      return cached;
    }
    return this.emptySnapshot('打开应用同步设备');
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    const formId = want.parameters !== undefined && want.parameters !== null
      ? `${want.parameters['ohos.extra.param.key.form_identity'] ?? ''}` : '';
    if (formId.length > 0) {
      registerFormId(this.filesDir(), formId);
    }
    const snapshot = this.currentSnapshot();
    return formBindingData.createFormBindingData(cardBindingData(snapshot));
  }

  onUpdateForm(formId: string): void {
    registerFormId(this.filesDir(), formId);
    const snapshot = this.currentSnapshot();
    try {
      formProvider.updateForm(formId, formBindingData.createFormBindingData(cardBindingData(snapshot)));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'updateForm failed');
    }
  }

  onFormEvent(formId: string, message: string): void {
    let msg = new CardMessage();
    try {
      msg = JSON.parse(message) as CardMessage;
    } catch (e) {
      return;
    }
    // Some card versions wrap the payload under a "message" string field.
    if (msg.action.length === 0 && msg.message.length > 0) {
      try {
        msg = JSON.parse(msg.message) as CardMessage;
      } catch (e) {
        return;
      }
    }
    this.handleEvent(formId, msg);
  }

  private async handleEvent(formId: string, msg: CardMessage): Promise<void> {
    if (msg.action === 'refresh') {
      await this.refreshFromCloud(formId);
      return;
    }
    if (msg.action === 'toggle' && msg.did.length > 0) {
      await this.toggleDevice(formId, msg.did);
    }
  }

  private async buildLiveSnapshot(): Promise<CardSnapshot | null> {
    const client = new MijiaClient(this.filesDir(), this.cacheDir());
    if (!client.loadAuth()) {
      return null;
    }
    const devices: DeviceInfo[] = await client.getDevices();
    const targets: DeviceInfo[] = [];
    for (let i = 0; i < devices.length; i++) {
      if (devices[i].online && supportsCardPower(devices[i])) {
        targets.push(devices[i]);
      }
    }
    const states = await client.readPowerStates(targets);
    const snapshot = buildCardSnapshot(devices, states, '');
    writeCardSnapshot(this.filesDir(), snapshot);
    return snapshot;
  }

  private async refreshFromCloud(formId: string): Promise<void> {
    let snapshot: CardSnapshot;
    try {
      const live = await this.buildLiveSnapshot();
      snapshot = live !== null ? live : this.emptySnapshot('请先在应用中登录');
    } catch (e) {
      snapshot = this.currentSnapshot();
      snapshot.updatedAt = Date.now();
      snapshot.message = '刷新失败，请打开应用重试';
    }
    await this.pushSnapshot(formId, snapshot);
  }

  private async toggleDevice(formId: string, did: string): Promise<void> {
    const client = new MijiaClient(this.filesDir(), this.cacheDir());
    if (!client.loadAuth()) {
      await this.pushSnapshot(formId, this.emptySnapshot('请先在应用中登录'));
      return;
    }
    try {
      const devices = await client.getDevices();
      let target: DeviceInfo | null = null;
      for (let i = 0; i < devices.length; i++) {
        if (devices[i].did === did) {
          target = devices[i];
          break;
        }
      }
      if (target === null) {
        await this.pushSnapshot(formId, this.emptySnapshot('未找到该设备'));
        return;
      }
      await client.togglePower(target);
      const targets: DeviceInfo[] = [];
      for (let i = 0; i < devices.length; i++) {
        if (devices[i].online && supportsCardPower(devices[i])) {
          targets.push(devices[i]);
        }
      }
      const states = await client.readPowerStates(targets);
      const snapshot = buildCardSnapshot(devices, states, '');
      writeCardSnapshot(this.filesDir(), snapshot);
      await this.pushSnapshot(formId, snapshot);
    } catch (e) {
      const err = e as Error;
      const snapshot = this.currentSnapshot();
      snapshot.updatedAt = Date.now();
      snapshot.message = `操作失败：${err.message}`;
      await this.pushSnapshot(formId, snapshot);
    }
  }

  private async pushSnapshot(formId: string, snapshot: CardSnapshot): Promise<void> {
    try {
      await formProvider.updateForm(formId, formBindingData.createFormBindingData(cardBindingData(snapshot)));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'updateForm failed');
    }
  }

  onRemoveForm(formId: string): void {
    unregisterFormId(this.filesDir(), formId);
  }

  onAcquireFormState(want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }
}
