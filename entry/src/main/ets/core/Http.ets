// Thin HTTP wrapper over @kit.NetworkKit.
import { http } from '@kit.NetworkKit';

export interface HttpResult {
  status: number;
  body: string;
  headers: Map<string, string>;
}

export async function httpGet(url: string, headers: Record<string, string>,
  connectTimeoutMs: number = 15000, readTimeoutMs: number = 15000): Promise<HttpResult> {
  return httpRequest(url, http.RequestMethod.GET, headers, '', connectTimeoutMs, readTimeoutMs);
}

export async function httpPost(url: string, headers: Record<string, string>, body: string,
  connectTimeoutMs: number = 15000, readTimeoutMs: number = 15000): Promise<HttpResult> {
  return httpRequest(url, http.RequestMethod.POST, headers, body, connectTimeoutMs, readTimeoutMs);
}

export async function httpRequest(url: string, method: http.RequestMethod,
  headers: Record<string, string>, body: string,
  connectTimeoutMs: number = 15000, readTimeoutMs: number = 15000): Promise<HttpResult> {
  const request = http.createHttp();
  try {
    const options: http.HttpRequestOptions = {
      method: method,
      header: headers,
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: connectTimeoutMs,
      readTimeout: readTimeoutMs,
      usingCache: false,
    };
    const response = await request.request(url, options);
    const outHeaders = new Map<string, string>();
    if (response.header) {
      const headerObj = response.header as Record<string, Object>;
      const names = Object.keys(headerObj);
      for (let i = 0; i < names.length; i++) {
        const key = names[i];
        const value = headerObj[key];
        if (typeof value === 'string') {
          outHeaders.set(key.toLowerCase(), value as string);
        } else if (Array.isArray(value)) {
          const list = value as string[];
          outHeaders.set(key.toLowerCase(), list.join('; '));
        }
      }
    }
    let text = '';
    if (typeof response.result === 'string') {
      text = response.result as string;
    } else if (response.result !== undefined && response.result !== null) {
      text = JSON.stringify(response.result);
    }
    return { status: response.responseCode, body: text, headers: outHeaders };
  } finally {
    request.destroy();
  }
}
