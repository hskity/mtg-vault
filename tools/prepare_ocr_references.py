"""Fetch pinned public test images; never included in production APK or Git."""
import hashlib
import json
from pathlib import Path
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
manifest = ROOT / 'test/fixtures/ocr_reference_027.json'
output = ROOT / 'android/app/src/androidTest/assets/reference_022'
output.mkdir(parents=True, exist_ok=True)
for row in json.loads(manifest.read_text()):
    if not row['source'].startswith('https://cards.scryfall.io/'):
        raise ValueError('Unexpected reference host')
    path = output / row['file']
    data = path.read_bytes() if path.exists() else urllib.request.urlopen(
        urllib.request.Request(row['source'], headers={'User-Agent': 'MTGVaultReferenceTest/0.1.22'})
    ).read()
    if hashlib.sha256(data).hexdigest() != row['sha256']:
        raise ValueError(f'Reference changed: {path.name}')
    path.write_bytes(data)
(output / 'manifest.json').write_bytes(manifest.read_bytes())
print(f'{len(json.loads(manifest.read_text()))} pinned public references ready')
