// Device form-factor based login policy:
//   phone        -> official Xiaomi web login page (phone number + SMS code / password)
//   tablet / 2in1 -> native QR code login (scanned with the Mijia app)
import { deviceInfo } from '@kit.BasicServicesKit';

export function isPhoneFormFactor(): boolean {
  try {
    const type = `${deviceInfo.deviceType}`.toLowerCase();
    return type === 'phone';
  } catch (e) {
    // Fall back to phone login (the safer option for handset-like devices).
    return true;
  }
}

export function loginModeForDevice(): string {
  return isPhoneFormFactor() ? 'phone' : 'qr';
}
