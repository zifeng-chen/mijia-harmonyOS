// Reference implementation of the QR encoder used to validate the ArkTS port.
const ALIGN = {
  1: [], 2: [6, 18], 3: [6, 22], 4: [6, 26], 5: [6, 30], 6: [6, 34],
  7: [6, 22, 38], 8: [6, 24, 42], 9: [6, 26, 46], 10: [6, 28, 50],
};
// groups: [dataCodewords, totalCodewords, blockCount]
const BLOCKS = {
  M: {
    1: [[16, 26, 1]], 2: [[28, 44, 1]], 3: [[44, 70, 1]], 4: [[32, 50, 2]], 5: [[43, 67, 2]],
    6: [[27, 43, 4]], 7: [[31, 49, 4]], 8: [[38, 60, 2], [39, 61, 2]],
    9: [[36, 58, 3], [37, 59, 2]], 10: [[43, 69, 4], [44, 70, 1]],
  },
  L: {
    1: [[19, 26, 1]], 2: [[34, 44, 1]], 3: [[55, 70, 1]], 4: [[80, 100, 1]], 5: [[108, 134, 1]],
    6: [[68, 86, 2]], 7: [[78, 98, 2]], 8: [[97, 121, 2]], 9: [[116, 146, 2]],
    10: [[68, 86, 2], [69, 87, 2]],
  },
};
const EXP = new Array(512);
const LOG = new Array(256);
{
  let x = 1;
  for (let i = 0; i < 255; i++) {
    EXP[i] = x;
    LOG[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i++) EXP[i] = EXP[i - 255];
}
function gfMul(a, b) {
  if (a === 0 || b === 0) return 0;
  return EXP[LOG[a] + LOG[b]];
}
function rsGenerator(ecLen) {
  let g = [1];
  for (let i = 0; i < ecLen; i++) {
    const next = new Array(g.length + 1).fill(0);
    for (let j = 0; j < g.length; j++) {
      next[j] ^= g[j];
      next[j + 1] ^= gfMul(g[j], EXP[i]);
    }
    g = next;
  }
  return g;
}
function rsRemainder(data, ecLen) {
  const g = rsGenerator(ecLen);
  const rem = new Array(ecLen).fill(0);
  for (let i = 0; i < data.length; i++) {
    const factor = data[i] ^ rem[0];
    rem.shift();
    rem.push(0);
    if (factor !== 0) {
      for (let j = 0; j < ecLen; j++) rem[j] ^= gfMul(g[j + 1], factor);
    }
  }
  return rem;
}
function totalData(v, level) {
  let n = 0;
  for (const [dc, tc, count] of BLOCKS[level][v]) n += dc * count;
  return n;
}
export function makeQr(text) {
  const bytes = Array.from(new TextEncoder().encode(text));
  let version = 0;
  let level = '';
  for (const lv of ['M', 'L']) {
    for (let v = 1; v <= 10; v++) {
      const countBits = v <= 9 ? 8 : 16;
      const capBits = totalData(v, lv) * 8;
      if (4 + countBits + bytes.length * 8 <= capBits) {
        version = v;
        level = lv;
        break;
      }
    }
    if (version) break;
  }
  if (!version) throw new Error('QR data too long');
  const dataCodewords = totalData(version, level);
  const bits = [];
  const push = (val, len) => {
    for (let i = len - 1; i >= 0; i--) bits.push((val >>> i) & 1);
  };
  push(4, 4);
  push(bytes.length, version <= 9 ? 8 : 16);
  for (const b of bytes) push(b, 8);
  const capBits = dataCodewords * 8;
  for (let i = 0; i < 4 && bits.length < capBits; i++) bits.push(0);
  while (bits.length % 8 !== 0) bits.push(0);
  const dataBytes = [];
  for (let i = 0; i < bits.length; i += 8) {
    let b = 0;
    for (let j = 0; j < 8; j++) b = (b << 1) | bits[i + j];
    dataBytes.push(b);
  }
  const pads = [0xec, 0x11];
  let pi = 0;
  while (dataBytes.length < dataCodewords) dataBytes.push(pads[pi++ % 2]);
  // blocks
  const dataBlocks = [];
  const ecBlocks = [];
  const groups = BLOCKS[level][version];
  const ecLen = groups[0][1] - groups[0][0];
  let offset = 0;
  for (const [dc, tc, count] of groups) {
    for (let k = 0; k < count; k++) {
      const block = dataBytes.slice(offset, offset + dc);
      offset += dc;
      dataBlocks.push(block);
      ecBlocks.push(rsRemainder(block, ecLen));
    }
  }
  const inter = [];
  const maxData = Math.max(...dataBlocks.map((b) => b.length));
  for (let i = 0; i < maxData; i++) {
    for (const block of dataBlocks) if (i < block.length) inter.push(block[i]);
  }
  for (let i = 0; i < ecLen; i++) {
    for (const ec of ecBlocks) inter.push(ec[i]);
  }
  const stream = [];
  for (const byte of inter) {
    for (let k = 7; k >= 0; k--) stream.push((byte >>> k) & 1);
  }
  // matrix
  const size = 17 + 4 * version;
  const grid = Array.from({ length: size }, () => new Array(size).fill(-1));
  const set = (x, y, dark) => {
    if (x >= 0 && x < size && y >= 0 && y < size) grid[y][x] = dark ? 1 : 0;
  };
  const finder = (ox, oy) => {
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
  for (const r of ALIGN[version]) {
    for (const c of ALIGN[version]) {
      if ((r === 6 && c === 6) || (r === 6 && c === size - 7) || (r === size - 7 && c === 6)) continue;
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          set(c + dx, r + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
        }
      }
    }
  }
  // format bits (mask 0)
  const ecBits = level === 'M' ? 0 : 1;
  const data = (ecBits << 3) | 0;
  let rem = data;
  for (let i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
  const fmt = ((data << 10) | rem) ^ 0x5412;
  const fbit = (i) => ((fmt >>> i) & 1) !== 0;
  for (let i = 0; i <= 5; i++) set(8, i, fbit(i));
  set(8, 7, fbit(6));
  set(8, 8, fbit(7));
  set(7, 8, fbit(8));
  for (let i = 9; i < 15; i++) set(14 - i, 8, fbit(i));
  for (let i = 0; i < 8; i++) set(size - 1 - i, 8, fbit(i));
  for (let i = 8; i < 15; i++) set(8, size - 15 + i, fbit(i));
  set(8, size - 8, true);
  if (version >= 7) {
    let vrem = version;
    for (let i = 0; i < 12; i++) vrem = (vrem << 1) ^ ((vrem >>> 11) * 0x1f25);
    const vbits = (version << 12) | vrem;
    for (let i = 0; i < 18; i++) {
      const dark = ((vbits >>> i) & 1) !== 0;
      const a = size - 11 + (i % 3);
      const b = Math.floor(i / 3);
      set(a, b, dark);
      set(b, a, dark);
    }
  }
  // data
  let idx = 0;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5;
    for (let vert = 0; vert < size; vert++) {
      for (let j = 0; j < 2; j++) {
        const x = right - j;
        const upward = ((right + 1) & 2) === 0;
        const y = upward ? size - 1 - vert : vert;
        if (grid[y][x] === -1) {
          let bit = idx < stream.length ? stream[idx] : 0;
          idx++;
          if ((x + y) % 2 === 0) bit ^= 1;
          grid[y][x] = bit;
        }
      }
    }
  }
  return { version, level, size, grid };
}
