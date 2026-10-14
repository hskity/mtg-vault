"""Impede build sem registro nativo de SQLite, câmera e OCR."""
from pathlib import Path
import json
import argparse
import struct
import zipfile

root = Path(__file__).resolve().parents[1]
metadata = root / '.flutter-plugins-dependencies'
registry = root / 'android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java'
if not metadata.exists() or not registry.exists():
    raise SystemExit('Registro Android ausente: execute flutter pub get APÓS gerar/copiar android/.')
plugins = json.loads(metadata.read_text())['plugins']['android']
names = {plugin['name'] for plugin in plugins}
required = {
    'sqflite_android': 'com.tekartik.sqflite.SqflitePlugin',
    'camera_android_camerax': 'io.flutter.plugins.camerax.CameraAndroidCameraxPlugin',
    'google_mlkit_text_recognition': 'com.google_mlkit_text_recognition.GoogleMlKitTextRecognitionPlugin',
    'google_mlkit_commons': 'com.google_mlkit_commons.GoogleMlKitCommonsPlugin',
}
text = registry.read_text()
for name, classname in required.items():
    if name not in names or f'new {classname}(' not in text:
        raise SystemExit(f'Plugin Android não registrado: {name}')
print('SQLite, câmera e OCR registrados para Android.')

parser = argparse.ArgumentParser()
parser.add_argument('--apk', type=Path)
args = parser.parse_args()
if args.apk:
    # R8 pode renomear classes. Conferir as definições DEX pelo mapeamento
    # da mesma compilação, em vez de procurar apenas strings de logs.
    mapping = root / 'build/app/outputs/mapping/release/mapping.txt'
    renamed = {}
    if mapping.exists():
        for line in mapping.read_text().splitlines():
            if line and not line[0].isspace() and ' -> ' in line and line.endswith(':'):
                original, target = line[:-1].split(' -> ', 1)
                renamed[original] = target
    defined = set()
    constructors = set()
    with zipfile.ZipFile(args.apk) as apk:
        for name in apk.namelist():
            if not name.startswith('classes') or not name.endswith('.dex'):
                continue
            data = apk.read(name)
            def integer(offset):
                return struct.unpack_from('<I', data, offset)[0]
            strings = []
            for index in range(integer(56)):
                offset = integer(integer(60) + 4 * index)
                while data[offset] & 128:
                    offset += 1
                offset += 1
                end = data.index(b'\x00', offset)
                strings.append(data[offset:end].decode('utf-8', errors='replace'))
            types = [strings[integer(integer(68) + 4 * i)] for i in range(integer(64))]
            for index in range(integer(96)):
                entry = integer(100) + 32 * index
                descriptor = types[integer(entry)]
                defined.add(descriptor)
                offset = integer(entry + 24)
                if not offset:
                    continue
                def uleb():
                    value = shift = 0
                    while True:
                        byte = data[position[0]]
                        position[0] += 1
                        value |= (byte & 127) << shift
                        if not byte & 128:
                            return value
                        shift += 7
                position = [offset]
                static, instance, direct, virtual = [uleb() for _ in range(4)]
                for _ in range(static + instance):
                    uleb(); uleb()
                method_index = 0
                for _ in range(direct):
                    method_index += uleb()
                    access, code = uleb(), uleb()
                    method = integer(92) + method_index * 8
                    proto = struct.unpack_from('<H', data, method + 2)[0]
                    name = strings[integer(method + 4)]
                    parameters = integer(integer(76) + proto * 12 + 8)
                    if name == '<init>' and parameters == 0 and access & 1 and code:
                        constructors.add(descriptor)
    for classname in [*required.values(), 'io.flutter.plugins.GeneratedPluginRegistrant']:
        target = renamed.get(classname, classname)
        descriptor = 'L' + target.replace('.', '/') + ';'
        if descriptor not in defined:
            raise SystemExit(f'Classe nativa ausente no APK: {classname}')
    print('APK contém as classes nativas de SQLite, câmera, OCR e o registrador Flutter.')
    for classname in [
        'com.google.mlkit.common.internal.CommonComponentRegistrar',
        'com.google.mlkit.vision.common.internal.VisionCommonRegistrar',
        'com.google.mlkit.vision.text.internal.TextRegistrar',
    ]:
        descriptor = 'L' + classname.replace('.', '/') + ';'
        if descriptor not in constructors:
            raise SystemExit(f'Construtor público ML Kit ausente no APK: {classname}')
    print('Construtores públicos dos registradores ML Kit preservados no DEX.')
