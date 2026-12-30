// MD5（RFC 1321）。只用來組 eapi 的校驗值，不是拿來保密。
// 測試向量在 test/plugins/netease_crypto_test.dart。

const SHIFTS = [
  [7, 12, 17, 22],
  [5, 9, 14, 20],
  [4, 11, 16, 23],
  [6, 10, 15, 21],
] as const;

/** RFC 1321 §3.4 的 T：floor(2^32 × |sin(i + 1)|)。 */
const T = Array.from({ length: 64 }, (_, i) =>
  Math.floor(Math.abs(Math.sin(i + 1)) * 2 ** 32),
);

export function md5(message: readonly number[]): number[] {
  const data = [...message, 0x80];
  while (data.length % 64 !== 56) data.push(0);
  // 長度是 64 位元、低位在前；訊息不到 512 MB，高 32 位一定是 0。
  data.push(...littleEndian(message.length * 8), 0, 0, 0, 0);

  let [a0, b0, c0, d0] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476];
  for (let block = 0; block < data.length; block += 64) {
    const words = Array.from({ length: 16 }, (_, i) => {
      const at = block + i * 4;
      return (
        data[at]! | (data[at + 1]! << 8) | (data[at + 2]! << 16) | (data[at + 3]! << 24)
      );
    });
    let [a, b, c, d] = [a0, b0, c0, d0];
    for (let i = 0; i < 64; i++) {
      const round = i >> 4;
      let f: number;
      let word: number;
      if (round === 0) {
        f = (b & c) | (~b & d);
        word = i;
      } else if (round === 1) {
        f = (d & b) | (~d & c);
        word = (5 * i + 1) % 16;
      } else if (round === 2) {
        f = b ^ c ^ d;
        word = (3 * i + 5) % 16;
      } else {
        f = c ^ (b | ~d);
        word = (7 * i) % 16;
      }
      const sum = (a + f + T[i]! + words[word]!) | 0;
      const shift = SHIFTS[round]![i % 4]!;
      a = d;
      d = c;
      c = b;
      b = (b + ((sum << shift) | (sum >>> (32 - shift)))) | 0;
    }
    a0 = (a0 + a) | 0;
    b0 = (b0 + b) | 0;
    c0 = (c0 + c) | 0;
    d0 = (d0 + d) | 0;
  }
  return [a0, b0, c0, d0].flatMap(littleEndian);
}

function littleEndian(word: number): number[] {
  return [word & 0xff, (word >>> 8) & 0xff, (word >>> 16) & 0xff, (word >>> 24) & 0xff];
}
