import test from 'node:test';
import assert from 'node:assert/strict';
import { onRequestGet } from '../functions/api/genplist.js';

const U = 'http://127.0.0.1:8080/9d84dce2-673b-4945-a8b7-dce9c0ff644d.ipa';
const call = q => onRequestGet({ request: new Request('https://ipastrong.pages.dev/api/genplist?' + new URLSearchParams(q)) });

test('valid request returns XML manifest with exact URL', async () => {
  const r = await call({ bundleid: 'com.example.app', name: 'Example App', version: '1.0', fetchurl: U });
  assert.equal(r.status, 200);
  assert.match(r.headers.get('content-type'), /text\/xml/);
  const body = await r.text();
  assert.ok(body.includes(`<string>${U}</string>`));
  assert.ok(body.includes('<string>com.example.app</string>'));
});

test('arabic, ampersand and plus in name are escaped, not broken', async () => {
  const r = await call({ bundleid: 'com.a.b', name: 'سترونغ & Plus+ <x>', version: '2.0', fetchurl: U });
  const body = await r.text();
  assert.ok(body.includes('سترونغ &amp; Plus+ &lt;x&gt;'));
  assert.ok(!body.includes('<x>'));
});

test('rejects non-loopback package URLs', async () => {
  for (const f of ['https://evil.example/a.ipa', 'http://192.168.1.5:8080/9d84dce2-673b-4945-a8b7-dce9c0ff644d.ipa',
                   'http://127.0.0.1:8080/../etc.ipa', 'http://127.0.0.1:9090/9d84dce2-673b-4945-a8b7-dce9c0ff644d.ipa']) {
    const r = await call({ bundleid: 'com.a.b', name: 'x', version: '1', fetchurl: f });
    assert.equal(r.status, 400, f);
  }
});

test('rejects bad bundle id and version', async () => {
  assert.equal((await call({ bundleid: 'com.a b', name: 'x', version: '1', fetchurl: U })).status, 400);
  assert.equal((await call({ bundleid: 'com.a.b', name: 'x', version: '1<2', fetchurl: U })).status, 400);
});
