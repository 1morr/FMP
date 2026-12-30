// AES-128-ECB 加密、PKCS#7 補位（FIPS 197、NIST SP 800-38A、RFC 5652 §6.3）。
// 只有加密方向。eapi 的金鑰是公開的固定值，這裡不保護任何秘密，所以不防時間
// 側通道；別拿去加密真的秘密。測試向量在 test/plugins/netease_crypto_test.dart。

/** GF(2^8) 乘以 x，模 x^8 + x^4 + x^3 + x + 1。 */
function double(value: number): number {
  return ((value << 1) ^ (value & 0x80 ? 0x11b : 0)) & 0xff;
}

const SBOX = createSbox();

/** FIPS 197 §5.1.1：乘法反元素再做仿射變換。3 是生成元，q 一直是 p 的反元素。 */
function createSbox(): number[] {
  const box = new Array<number>(256).fill(0);
  let p = 1;
  let q = 1;
  do {
    p = p ^ double(p);
    // 除以 3。
    q ^= q << 1;
    q ^= q << 2;
    q ^= q << 4;
    q &= 0xff;
    if (q & 0x80) q ^= 0x09;
    const rotated = q * 0x101;
    box[p] =
      (q ^ (rotated >> 7) ^ (rotated >> 6) ^ (rotated >> 5) ^ (rotated >> 4) ^ 0x63) &
      0xff;
  } while (p !== 1);
  box[0] = 0x63;
  return box;
}

/** 11 把回合金鑰接在一起，共 176 個位元組。 */
function expandKey(key: readonly number[]): number[] {
  const out = [...key];
  let rcon = 1;
  for (let i = 16; i < 176; i += 4) {
    let word = out.slice(i - 4, i);
    if (i % 16 === 0) {
      word = [word[1]!, word[2]!, word[3]!, word[0]!].map((b) => SBOX[b]!);
      word[0]! ^= rcon;
      rcon = double(rcon);
    }
    for (let j = 0; j < 4; j++) out.push(out[i - 16 + j]! ^ word[j]!);
  }
  return out;
}

function encryptBlock(block: readonly number[], keys: readonly number[]): number[] {
  let state = block.map((b, i) => b ^ keys[i]!);
  for (let round = 1; round <= 10; round++) {
    // SubBytes 與 ShiftRows：第 i 個位元組在第 i % 4 列，往左移那麼多欄。
    const shifted = state.map((_, i) => SBOX[state[(i + 4 * (i % 4)) % 16]!]!);
    const mixed = round === 10 ? shifted : mixColumns(shifted);
    state = mixed.map((b, i) => b ^ keys[round * 16 + i]!);
  }
  return state;
}

function mixColumns(state: readonly number[]): number[] {
  return state.map((b, i) => {
    const column = i - (i % 4);
    const at = (row: number) => state[column + ((i + row) % 4)]!;
    return double(b) ^ double(at(1)) ^ at(1) ^ at(2) ^ at(3);
  });
}

export function aes128EcbEncrypt(
  message: readonly number[],
  key: readonly number[],
): number[] {
  const padding = 16 - (message.length % 16);
  const data = [...message, ...new Array<number>(padding).fill(padding)];
  const keys = expandKey(key);
  const out: number[] = [];
  for (let i = 0; i < data.length; i += 16) {
    out.push(...encryptBlock(data.slice(i, i + 16), keys));
  }
  return out;
}
