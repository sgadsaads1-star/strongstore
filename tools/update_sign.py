#!/usr/bin/env python3
"""Sign StrongStore update metadata (version.json) with Ed25519.

  keygen  OUT_DIR            create update_private.pem (keep offline!) and print the public key
  sign    KEY.pem IPA URL VERSION BUILD [--notes TEXT] [-o version.json]
  verify  version.json PUBLIC_KEY_BASE64

The private key must never be committed, uploaded, or pasted in chat.
"""
import argparse
import base64
import hashlib
import json
import os
import sys
import time
import zipfile
import plistlib

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

BUNDLE_ID = 'com.ipastrong.sign'


def keygen(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, 'update_private.pem')
    if os.path.exists(path):
        sys.exit(f'refusing to overwrite {path}')
    key = Ed25519PrivateKey.generate()
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'wb') as f:
        f.write(pem)
    pub = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    print('private key:', path)
    print('public key (put in Config.updatePublicKey):', base64.b64encode(pub).decode())


def ipa_info(path):
    with zipfile.ZipFile(path) as z:
        name = next(n for n in z.namelist() if n.count('/') == 2 and n.endswith('.app/Info.plist'))
        return plistlib.loads(z.read(name))


def sign(key_path, ipa, url, version, build, notes, out):
    if not url.startswith('https://'):
        sys.exit('url must be https')
    info = ipa_info(ipa)
    if info.get('CFBundleIdentifier') != BUNDLE_ID:
        sys.exit(f"IPA bundle ID is {info.get('CFBundleIdentifier')!r}, expected {BUNDLE_ID}")
    data = open(ipa, 'rb').read()
    payload = {
        'bundleID': BUNDLE_ID, 'version': version, 'build': int(build), 'url': url,
        'size': len(data), 'sha256': hashlib.sha256(data).hexdigest(),
        'notes': notes, 'minIOS': info.get('MinimumOSVersion'), 'issued': int(time.time()),
    }
    raw = json.dumps(payload, ensure_ascii=False, separators=(',', ':')).encode()
    key = serialization.load_pem_private_key(open(key_path, 'rb').read(), password=None)
    env = {'payload': base64.b64encode(raw).decode(), 'signature': base64.b64encode(key.sign(raw)).decode()}
    with open(out, 'w', encoding='utf-8') as f:
        json.dump(env, f, indent=1)
    print('wrote', out, payload['version'], payload['build'], payload['sha256'][:12])


def verify(path, pub_b64):
    env = json.load(open(path, encoding='utf-8'))
    raw = base64.b64decode(env['payload'])
    Ed25519PublicKey.from_public_bytes(base64.b64decode(pub_b64)).verify(base64.b64decode(env['signature']), raw)
    payload = json.loads(raw)
    assert payload['bundleID'] == BUNDLE_ID and payload['url'].startswith('https://')
    print('OK', payload['version'], payload['build'])
    return payload


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest='cmd', required=True)
    k = sub.add_parser('keygen'); k.add_argument('out_dir')
    s = sub.add_parser('sign')
    for a in ('key', 'ipa', 'url', 'version', 'build'):
        s.add_argument(a)
    s.add_argument('--notes', default=''); s.add_argument('-o', '--out', default='version.json')
    v = sub.add_parser('verify'); v.add_argument('file'); v.add_argument('pub')
    a = ap.parse_args()
    if a.cmd == 'keygen':
        keygen(a.out_dir)
    elif a.cmd == 'sign':
        sign(a.key, a.ipa, a.url, a.version, a.build, a.notes, a.out)
    else:
        verify(a.file, a.pub)


if __name__ == '__main__':
    main()
