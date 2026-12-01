import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const assets = ['home', 'effects', 'eel2', 'plugins', 'chain', 'visualization', 'settings-light', 'settings-dark'];

function readVp8Dimensions(bytes) {
  assert.equal(bytes.subarray(0, 4).toString('ascii'), 'RIFF');
  assert.equal(bytes.subarray(8, 12).toString('ascii'), 'WEBP');

  let offset = 12;
  while (offset + 8 <= bytes.length) {
    const chunkName = bytes.toString('ascii', offset, offset + 4);
    const chunkSize = bytes.readUInt32LE(offset + 4);
    const payloadOffset = offset + 8;
    const payloadEnd = payloadOffset + chunkSize;
    assert.ok(payloadEnd <= bytes.length, `${chunkName} chunk exceeds file length`);

    if (chunkName === 'VP8 ') {
      assert.ok(chunkSize >= 10, 'VP8 frame header is truncated');
      const frame = bytes.subarray(payloadOffset, payloadEnd);
      assert.deepEqual(
        [...frame.subarray(3, 6)],
        [0x9d, 0x01, 0x2a],
        'VP8 start code is missing',
      );
      return {
        width: frame.readUInt16LE(6) & 0x3fff,
        height: frame.readUInt16LE(8) & 0x3fff,
      };
    }

    offset = payloadEnd + (chunkSize % 2);
  }

  assert.fail('WebP file does not contain a VP8 frame');
}

for (const name of assets) {
  test(`${name} is a non-empty 1600x900 WebP asset`, async () => {
    const bytes = await readFile(new URL(`../assets/images/${name}.webp`, import.meta.url));
    const { width, height } = readVp8Dimensions(bytes);
    assert.equal(width, 1600, `${name} width must be 1600`);
    assert.equal(height, 900, `${name} height must be 900`);
    assert.ok(bytes.length > 10_000);
  });
}
