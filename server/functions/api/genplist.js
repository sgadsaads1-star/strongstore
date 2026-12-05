/* GET /api/genplist?bundleid=..&name=..&version=..&fetchurl=..
   OTA manifest for StrongStore's semi-local install.
   Only accepts a loopback IPA URL (http://127.0.0.1:8080/<uuid>.ipa), so this
   endpoint cannot be used to make install links for files hosted elsewhere.
   No IPA, certificate or password ever reaches this server. */

const BUNDLE = /^[A-Za-z0-9.-]{1,155}$/;
const VERSION = /^[A-Za-z0-9._-]{1,32}$/;
const FETCH = /^http:\/\/127\.0\.0\.1:8080\/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\.ipa$/;

const xml = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;' }[c]));

const bad = reason => new Response(JSON.stringify({ ok: false, reason }), {
  status: 400,
  headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' },
});

export function buildManifest({ bundleid, name, version, fetchurl }) {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key>
          <string>software-package</string>
          <key>url</key>
          <string>${xml(fetchurl)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key>
        <string>${xml(bundleid)}</string>
        <key>bundle-version</key>
        <string>${xml(version)}</string>
        <key>kind</key>
        <string>software</string>
        <key>title</key>
        <string>${xml(name)}</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
`;
}

export function validate(params) {
  const p = {
    bundleid: params.get('bundleid') || '',
    name: params.get('name') || '',
    version: params.get('version') || '',
    fetchurl: params.get('fetchurl') || '',
  };
  if (!BUNDLE.test(p.bundleid)) return [null, 'bad_bundleid'];
  if (!VERSION.test(p.version)) return [null, 'bad_version'];
  if (!p.name || p.name.length > 100 || /[\u0000-\u001f]/.test(p.name)) return [null, 'bad_name'];
  if (!FETCH.test(p.fetchurl)) return [null, 'bad_fetchurl'];
  return [p, null];
}

export async function onRequestGet({ request }) {
  const [p, err] = validate(new URL(request.url).searchParams);
  if (err) return bad(err);
  return new Response(buildManifest(p), {
    headers: {
      'content-type': 'text/xml; charset=utf-8',
      'cache-control': 'no-store',
      'x-content-type-options': 'nosniff',
    },
  });
}
