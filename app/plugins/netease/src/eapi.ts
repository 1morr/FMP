// 網易雲客戶端 API（eapi）的請求加密：內容接上 MD5，再用固定金鑰做
// AES-128-ECB，寫成大寫的十六進位放進表單的 `params`。
//
// 金鑰與分隔字串是公開的網易雲客戶端裡每個人都一樣的固定值，不是憑證；和舊版
// （lib/core/utils/netease_crypto.dart）、公開的 NeteaseCloudMusicApi 專案
// （util/crypto.js 的 eapiKey）用的相同。2026-12-30 匿名實測可用。
import { aes128EcbEncrypt } from './aes';
import { hex, utf8Bytes } from './bytes';
import { md5 } from './md5';

const KEY = utf8Bytes('e82ckenh8dichen8');
const SEPARATOR = '-36cd479b6b5-';

/** [path] 是 `/api/…`，實際送到同名的 `/eapi/…`。回傳表單的內容。 */
export function eapiForm(path: string, payload: unknown): string {
  const text = JSON.stringify(payload);
  const digest = hex(md5(utf8Bytes(`nobody${path}use${text}md5forencrypt`)));
  const message = [path, text, digest].join(SEPARATOR);
  return `params=${hex(aes128EcbEncrypt(utf8Bytes(message), KEY)).toUpperCase()}`;
}
