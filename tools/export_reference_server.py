#!/usr/bin/env python3
"""Export only public card references and a compact catalog into a CasaOS kit.
Run from the app root. Source images are kept on the server, not installed on phone.
"""
import argparse, hashlib, html, io, json, shutil, re
from pathlib import Path
from PIL import Image
from build_local_catalog import OfficialSource


def export(package, cache, output):
    raw = package.read_bytes()
    envelope = json.loads(raw)
    payload = envelope['payload']
    if hashlib.sha256(payload.encode()).hexdigest() != envelope['sha256']:
        raise ValueError('Catalog integrity failed')
    data = json.loads(payload)
    version = data['version']
    if not re.fullmatch(r'[a-zA-Z0-9_.-]{1,80}', version):
        raise ValueError('Unsafe version')
    output.mkdir(parents=True, exist_ok=True)
    public = output / 'public'
    (public / 'images').mkdir(parents=True, exist_ok=True)
    (public / 'catalogs').mkdir(parents=True, exist_ok=True)
    target = public / 'catalogs' / (version + '.json')
    target.write_bytes(raw)
    source = OfficialSource(cache)
    by_id = {c['id']: c for c in data['cards']}
    images = []
    for ref in data['references']:
        c = by_id[ref['id']]
        if not re.fullmatch(r'[a-f0-9-]{36}', c['id']):
            raise ValueError('Unsafe card ID')
        face = int(ref.get('face', 0))
        faces = c.get('card_faces', [])
        urls = c.get('image_uris') or (faces[face].get('image_uris') if face < len(faces) else {}) or {}
        content = source.get(urls['normal'])
        with Image.open(io.BytesIO(content)) as image:
            image.verify()
        name = f"images/{c['id']}-{face}.jpg"
        (public / name).write_bytes(content)
        images.append({'path': name, 'id': c['id'], 'face': face, 'bytes': len(content),
                       'sha256': hashlib.sha256(content).hexdigest(), 'source': urls['normal']})
    manifest = {'format': 1, 'version': version, 'coverage': data['coverage'],
                'catalog': {'path': str(target.relative_to(public)), 'bytes': len(raw),
                            'sha256': hashlib.sha256(raw).hexdigest()}, 'images': images,
                'attribution': 'Card data and reference images: Scryfall; Magic: The Gathering artwork belongs to Wizards of the Coast and the respective artists. Unofficial MTG Vault project.'}
    (public / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2))
    page = f'''<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>MTG Referências</title><style>body{{font:18px system-ui;max-width:780px;margin:3rem auto;padding:1rem;background:#111827;color:#e5e7eb}}a{{color:#93c5fd}}img{{width:220px;max-width:90%}}</style><h1>MTG Referências</h1><p>Pacote {html.escape(version)}: {data['coverage']['identities']} identidades, {len(data['cards'])} impressões e {len(images)} referências públicas.</p><p><a href="catalogs/{html.escape(version)}.json" download>Baixar catálogo para o MTG Vault</a> · <a href="manifest.json">Cobertura e integridade</a></p><p>Depois de baixar o arquivo no Android, abra as configurações do Scanner → Catálogo e pacotes de referência → Importar pacote.</p><p>O catálogo pode reconhecer referências sem rede; a importação verifica a cobertura pela API oficial. Não inclui todas as cartas de Magic.</p><img src="{images[0]['path']}" alt="Exemplo de referência"><p>{html.escape(manifest['attribution'])}</p></html>'''
    (public / 'index.html').write_text(page)
    for config in ('docker-compose.yml', 'default.conf', 'README.md'):
        shutil.copyfile(Path('deploy/references') / config, output / config)
    total = sum(p.stat().st_size for p in public.rglob('*') if p.is_file())
    print(json.dumps({'images': len(images), 'bytes_public': total, 'catalog_bytes': len(raw), 'output': str(output)}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--package', type=Path, required=True)
    parser.add_argument('--cache', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    export(args.package, args.cache, args.output)
