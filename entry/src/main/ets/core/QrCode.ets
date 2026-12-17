// Clean-room QR Code encoder (Model 2, byte mode, EC level M/L, versions 1-10, mask 0).
// Validated module-by-module against the Python qrcode library (see spike/tools/qr-ref.mjs).
// Returns the module matrix; rendering is done by the caller with ArkUI Canvas.

export class QrMatrix {
  version: number = 0;
  size: number = 0;
  modules: boolean[][] = [];
}

const ALIGN: number[][] = [
  [],
  [],
  [6, 18],
  [6, 22],
  [6, 26],
  [6, 30],
  [6, 34],
  [6, 22, 38],
  [6, 24, 42],
  [6, 26, 46],
  [6, 28, 50],
];

// Groups per version: [dataCodewords, totalCodewords, blockCount]
const BLOCKS_M: number[][][] = [
  [],
  [[16, 26, 1]],
  [[28, 44, 1]],
  [[44, 70, 1]],
  [[32, 50, 2]],
  [[43, 67, 2]],
  [[27, 43, 4]],
  [[31, 49, 4]],
  [[38, 60, 2], [39, 61, 2]],
  [[36, 58, 3], [37, 59, 2]],
  [[43, 69, 4], [44, 70, 1]],
];

const BLOCKS_L: number[][][] = [
  [],
  [[19, 26, 1]],
  [[34, 44, 1]],
  [[55, 70, 1]],
  [[80, 100, 1]],
  [[108, 134, 1]],
  [[68, 86, 2]],
  [[78, 98, 2]],
  [[97, 121, 2]],
  [[116, 146, 2]],
  [[68, 86, 2], [69, 87, 2]],
];

class GfTables {
  exp: number[] = [];
  log: number[] = [];
}

function buildGf(): GfTables {
  const t = new GfTables();
  for (let i = 0; i < 512; i++) {
    t.exp.push(0);
  }
  for (let i = 0; i < 256; i++) {
    t.log.push(0);
  }
  let x = 1;
  for (let i = 0; i < 255; i++) {
    t.exp[i] = x;
    t.log[x] = i;
    x <<= 1;
    if ((x & 0x100) !== 0) {
      x ^= 0x11d;
    }
  }
  for (let i = 255; i < 512; i++) {
    t.exp[i] = t.exp[i - 255];
  }
  return t;
}

const GF: GfTables = buildGf();

function gfMul(a: number, b: number): number {
  if (a === 0 || b === 0) {
    return 0;
  }
  return GF.exp[GF.log[a] + GF.log[b]];
}

function rsGenerator(ecLen: number): number[] {
  let g: number[] = [1];
  for (let i = 0; i < ecLen; i++) {
    const next: number[] = [];
    for (let k = 0; k <= g.length; k++) {
      next.push(0);
    }
    for (let j = 0; j < g.length; j++) {
      next[j] ^= g[j];
      next[j + 1] ^= gfMul(g[j], GF.exp[i]);
    }
    g = next;
  }
  return g;
}

function rsRemainder(data: number[], ecLen: number): number[] {
  const g = rsGenerator(ecLen);
  const rem: number[] = [];
  for (let i = 0; i < ecLen; i++) {
    rem.push(0);
  }
  for (let i = 0; i < data.length; i++) {
    const factor = data[i] ^ rem[0];
    rem.shift();
    rem.push(0);
    if (factor !== 0) {
      for (let j = 0; j < ecLen; j++) {
        rem[j] ^= gfMul(g[j + 1], factor);
      }
    }
  }
  return rem;
}

function totalDataCodewords(v: number, level: string): number {
  const table = level === 'M' ? BLOCKS_M : BLOCKS_L;
  const groups = table[v];
  let n = 0;
  for (let i = 0; i < groups.length; i++) {
    n += groups[i][0] * groups[i][2];
  }
  return n;
}

function utf8Bytes(text: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let code = text.charCodeAt(i);
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xc0 | (code >> 6));
      out.push(0x80 | (code & 0x3f));
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      const low = text.charCodeAt(i + 1);
      const cp = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
      i++;
      out.push(0xf0 | (cp >> 18));
      out.push(0x80 | ((cp >> 12) & 0x3f));
      out.push(0x80 | ((cp >> 6) & 0x3f));
      out.push(0x80 | (cp & 0x3f));
    } else {
      out.push(0xe0 | (code >> 12));
      out.push(0x80 | ((code >> 6) & 0x3f));
      out.push(0x80 | (code & 0x3f));
    }
  }
  return out;
}

/** Encodes text into a QR module matrix. Throws when the text exceeds version 10-L capacity. */
export function makeQrMatrix(text: string): QrMatrix {
  const bytes = utf8Bytes(text);
  let version = 0;
  let level = '';
  const levels: string[] = ['M', 'L'];
  for (let li = 0; li < levels.length && version === 0; li++) {
    const lv = levels[li];
    for (let v = 1; v <= 10; v++) {
      const countBits = v <= 9 ? 8 : 16;
      const capBits = totalDataCodewords(v, lv) * 8;
      if (4 + countBits + bytes.length * 8 <= capBits) {
        version = v;
        level = lv;
        break;
      }
    }
  }
  if (version === 0) {
    throw new Error('二维码内容过长');
  }

  const dataCodewords = totalDataCodewords(version, level);
  const bits: number[] = [];
  const pushBits = (val: number, len: number): void => {
    for (let i = len - 1; i >= 0; i--) {
      bits.push((val >>> i) & 1);
    }
  };
  pushBits(4, 4);
  pushBits(bytes.length, version <= 9 ? 8 : 16);
  for (let i = 0; i < bytes.length; i++) {
    pushBits(bytes[i], 8);
  }
  const capBits = dataCodewords * 8;
  for (let i = 0; i < 4 && bits.length < capBits; i++) {
    bits.push(0);
  }
  while (bits.length % 8 !== 0) {
    bits.push(0);
  }
  const dataBytes: number[] = [];
  for (let i = 0; i < bits.length; i += 8) {
    let b = 0;
    for (let j = 0; j < 8; j++) {
      b = (b << 1) | bits[i + j];
    }
    dataBytes.push(b);
  }
  const pads: number[] = [0xec, 0x11];
  let padIdx = 0;
  while (dataBytes.length < dataCodewords) {
    dataBytes.push(pads[padIdx % 2]);
    padIdx++;
  }

  // Split into RS blocks and compute ECC.
  const groups = level === 'M' ? BLOCKS_M[version] : BLOCKS_L[version];
  const ecLen = groups[0][1] - groups[0][0];
  const dataBlocks: number[][] = [];
  const ecBlocks: number[][] = [];
  let offset = 0;
  for (let gi = 0; gi < groups.length; gi++) {
    const dc = groups[gi][0];
    const count = groups[gi][2];
    for (let k = 0; k < count; k++) {
      const block: number[] = [];
      for (let i = 0; i < dc; i++) {
        block.push(dataBytes[offset + i]);
      }
      offset += dc;
      dataBlocks.push(block);
      ecBlocks.push(rsRemainder(block, ecLen));
    }
  }
  const inter: number[] = [];
  let maxData = 0;
  for (let i = 0; i < dataBlocks.length; i++) {
    if (dataBlocks[i].length > maxData) {
      maxData = dataBlocks[i].length;
    }
  }
  for (let i = 0; i < maxData; i++) {
    for (let b = 0; b < dataBlocks.length; b++) {
      if (i < dataBlocks[b].length) {
        inter.push(dataBlocks[b][i]);
      }
    }
  }
  for (let i = 0; i < ecLen; i++) {
    for (let b = 0; b < ecBlocks.length; b++) {
      inter.push(ecBlocks[b][i]);
    }
  }
  const stream: number[] = [];
  for (let i = 0; i < inter.length; i++) {
    for (let k = 7; k >= 0; k--) {
      stream.push((inter[i] >>> k) & 1);
    }
  }

  // Build matrix.
  const size = 17 + 4 * version;
  const grid: number[][] = [];
  for (let y = 0; y < size; y++) {
    const row: number[] = [];
    for (let x = 0; x < size; x++) {
      row.push(-1);
    }
    grid.push(row);
  }
  const set = (x: number, y: number, dark: boolean): void => {
    if (x >= 0 && x < size && y >= 0 && y < size) {
      grid[y][x] = dark ? 1 : 0;
    }
  };
  const finder = (ox: number, oy: number): void => {
    for (let dy = -1; dy <= 7; dy++) {
      for (let dx = -1; dx <= 7; dx++) {
        const inFinder = dx >= 0 && dx <= 6 && dy >= 0 && dy <= 6;
        if (!inFinder) {
          set(ox + dx, oy + dy, false);
        } else {
          const dark = dx === 0 || dx === 6 || dy === 0 || dy === 6 ||
            (dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4);
          set(ox + dx, oy + dy, dark);
        }
      }
    }
  };
  finder(0, 0);
  finder(size - 7, 0);
  finder(0, size - 7);
  for (let i = 8; i < size - 8; i++) {
    set(i, 6, i % 2 === 0);
    set(6, i, i % 2 === 0);
  }
  const align = ALIGN[version];
  for (let ri = 0; ri < align.length; ri++) {
    for (let ci = 0; ci < align.length; ci++) {
      const r = align[ri];
      const c = align[ci];
      if ((r === 6 && c === 6) || (r === 6 && c === size - 7) || (r === size - 7 && c === 6)) {
        continue;
      }
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          const dist = Math.max(Math.abs(dx), Math.abs(dy));
          set(c + dx, r + dy, dist !== 1);
        }
      }
    }
  }
  // Format info, mask 0.
  const ecBits = level === 'M' ? 0 : 1;
  const fmtData = (ecBits << 3) | 0;
  let rem = fmtData;
  for (let i = 0; i < 10; i++) {
    rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
  }
  const fmt = ((fmtData << 10) | rem) ^ 0x5412;
  const fbit = (i: number): boolean => ((fmt >>> i) & 1) !== 0;
  for (let i = 0; i <= 5; i++) {
    set(8, i, fbit(i));
  }
  set(8, 7, fbit(6));
  set(8, 8, fbit(7));
  set(7, 8, fbit(8));
  for (let i = 9; i < 15; i++) {
    set(14 - i, 8, fbit(i));
  }
  for (let i = 0; i < 8; i++) {
    set(size - 1 - i, 8, fbit(i));
  }
  for (let i = 8; i < 15; i++) {
    set(8, size - 15 + i, fbit(i));
  }
  set(8, size - 8, true);
  if (version >= 7) {
    let vrem = version;
    for (let i = 0; i < 12; i++) {
      vrem = (vrem << 1) ^ ((vrem >>> 11) * 0x1f25);
    }
    const vbits = (version << 12) | vrem;
    for (let i = 0; i < 18; i++) {
      const dark = ((vbits >>> i) & 1) !== 0;
      const a = size - 11 + (i % 3);
      const b = Math.floor(i / 3);
      set(a, b, dark);
      set(b, a, dark);
    }
  }
  // Data modules.
  let idx = 0;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) {
      right = 5;
    }
    for (let vert = 0; vert < size; vert++) {
      for (let j = 0; j < 2; j++) {
        const x = right - j;
        const upward = ((right + 1) & 2) === 0;
        const y = upward ? size - 1 - vert : vert;
        if (grid[y][x] === -1) {
          let bit = idx < stream.length ? stream[idx] : 0;
          idx++;
          if ((x + y) % 2 === 0) {
            bit ^= 1;
          }
          grid[y][x] = bit;
        }
      }
    }
  }

  const result = new QrMatrix();
  result.version = version;
  result.size = size;
  for (let y = 0; y < size; y++) {
    const row: boolean[] = [];
    for (let x = 0; x < size; x++) {
      row.push(grid[y][x] === 1);
    }
    result.modules.push(row);
  }
  return result;
}
