// Exercise the production JS preload. Only the NDK frame is a stand-in.
import assert from 'node:assert/strict';
import { createRequire, registerHooks } from 'node:module';
import test from 'node:test';
import oracle from './image-attachment-oracle.json' with { type: 'json' };

assert.equal(process.platform, 'openharmony');
const native = '@dsh-go/ohos-native';
const fixture = new URL('image-output-fixture.cjs', import.meta.url).href;
const hooks = registerHooks({
  resolve(specifier, context, next) {
    return specifier === native ? { url: fixture, shortCircuit: true } : next(specifier, context);
  },
  load(url, context, next) {
    return url === fixture ? { format: 'commonjs', source: 'module.exports = {};', shortCircuit: true }
      : next(url, context);
  },
});

let frame;
try {
  const binding = { available: true, fixtureOnly: false, codecIdentity: oracle.identity.buildId,
    colorGetterPolicy: oracle.identity.colorGetterPolicy, inspect() {}, open: () => frame };
  createRequire(import.meta.url)(native).load = () => ({ binding });
  await import('../../ohos/image/preload.mjs');
} finally {
  hooks.deregister();
}
const codec = globalThis[Symbol.for('dsh.go.ohos.image-codec')];
const input = Buffer.from(oracle.cases[0].input.hex, 'hex');
const target = { width: 6, height: 4, maxBytes: 1024 };
// An opaque 6 x 4 WebP.
const webp = Buffer.from('52494646240000005745425056503820180000003001009d012a0600040002003425a400037000fefbfd5000', 'hex');

function setup({ stage = 'output-container', nativeStatus = 0, metadata = false, alpha = false } = {}) {
  const calls = [];
  const mime = alpha ? 'image/png' : 'image/jpeg';
  const data = alpha ? Buffer.from(oracle.cases[1].normalized.hex, 'hex') : webp;
  frame = {
    sourceFacts: { width: 6, height: 4, orientation: 1, mimeType: mime, hasAlpha: alpha },
    async encode({ format, width, height, softMaxBytes }) {
      calls.push(format);
      assert.deepEqual({ width, height, maxBytes: softMaxBytes }, target);
      if (format === 'jpeg') throw Object.assign(new Error(stage), { code: 'ATTACHMENT_WRITE_FAILED', stage, nativeStatus });
      const mimeType = 'image/webp';
      return { data, mimeType, quality: 85, encodedFacts: { mimeType, width, height, frameCount: 1,
        bitDepth: 8, orientation: 1, colorSpace: 'srgb', retainedMetadata: metadata, hasAlpha: alpha } };
    },
    close() { calls.push('close'); },
  };
  return calls;
}

test('an opaque JPEG rejected by output verification can use a verified WebP from the same frame', async () => {
  const calls = setup();
  const result = await codec.encode(input, target);
  assert.equal(result.mediaType, 'image/webp');
  assert.deepEqual(Buffer.from(result.data), webp);
  assert.deepEqual(calls, ['jpeg', 'webp', 'close']);
});

test('the alternate format must still pass all output checks', async () => {
  const calls = setup({ metadata: true });
  await assert.rejects(codec.encode(input, target), { stage: 'encoded-facts' });
  assert.deepEqual(calls, ['jpeg', 'webp', 'close']);
});

test('an explicit NDK JPEG encoding failure can retry the same frame once as WebP', async () => {
  const calls = setup({ stage: 'pack-data', nativeStatus: 7800301 }); // IMAGE_ENCODE_FAILED
  const result = await codec.encode(input, target);
  assert.equal(result.mediaType, 'image/webp');
  assert.deepEqual(Buffer.from(result.data), webp);
  assert.deepEqual(calls, ['jpeg', 'webp', 'close']);
});

test('other failures keep their native cause and alpha sources go straight to WebP', async () => {
  for (const [stage, nativeStatus] of [['pack-data', 0], ['pack-data', 7600103], ['packing-mime', 7800301]]) {
    const calls = setup({ stage, nativeStatus });
    await assert.rejects(codec.encode(input, target), { stage, nativeStatus });
    assert.deepEqual(calls, ['jpeg', 'close']);
  }
  const alphaCalls = setup({ alpha: true });
  const result = await codec.encode(Buffer.from(oracle.cases[1].input.hex, 'hex'), target);
  assert.equal(result.hasAlpha, true);
  assert.deepEqual(alphaCalls, ['webp', 'close']);
});
