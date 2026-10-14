"""Configura scaffold Android já gerado, sem instalar SDK ou executar builds."""
from pathlib import Path
import re
import shutil
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
ANDROID = 'http://schemas.android.com/apk/res/android'
TOOLS = 'http://schemas.android.com/tools'
ET.register_namespace('android', ANDROID)
ET.register_namespace('tools', TOOLS)
manifest = ROOT / 'android/app/src/main/AndroidManifest.xml'
if not manifest.exists():
    raise SystemExit('Gere o scaffold Android com Flutter antes de executar este script.')
tree = ET.parse(manifest)
node = tree.getroot()
def tag(value):
    return f'{{{ANDROID}}}{value}'
for permission in ['CAMERA', 'INTERNET']:
    full = f'android.permission.{permission}'
    if not any(p.get(tag('name')) == full for p in node.findall('uses-permission')):
        ET.SubElement(node, 'uses-permission', {tag('name'): full})
for permission in ['RECORD_AUDIO', 'READ_EXTERNAL_STORAGE', 'WRITE_EXTERNAL_STORAGE']:
    full = f'android.permission.{permission}'
    existing = next((p for p in node.findall('uses-permission') if p.get(tag('name')) == full), None)
    if existing is None:
        existing = ET.SubElement(node, 'uses-permission', {tag('name'): full})
    existing.set(f'{{{TOOLS}}}node', 'remove')
for feature in ['android.hardware.camera', 'android.hardware.camera.any']:
    existing = next((p for p in node.findall('uses-feature') if p.get(tag('name')) == feature), None)
    if existing is None:
        existing = ET.SubElement(node, 'uses-feature', {tag('name'): feature})
    existing.set(tag('required'), 'false')
app = node.find('application')
if app is None:
    raise SystemExit('Manifest sem application.')
app.set(tag('label'), 'MTG Vault')
app.set(tag('allowBackup'), 'false')
app.set(tag('icon'), '@drawable/vault_icon')
drawable = ROOT / 'android/app/src/main/res/drawable'
drawable.mkdir(parents=True, exist_ok=True)
shutil.copyfile(ROOT / 'tools/resources/vault_icon.xml', drawable / 'vault_icon.xml')
ET.indent(tree, space='    ')
tree.write(manifest, encoding='utf-8', xml_declaration=True)
gradle = ROOT / 'android/app/build.gradle.kts'
if not gradle.exists():
    raise SystemExit('Esperado scaffold Kotlin Gradle atual. Revise Android manualmente.')
text = gradle.read_text()
text, count = re.subn(r'minSdk\s*=\s*[^\n]+', 'minSdk = 24', text)
if count != 1:
    raise SystemExit('Não foi possível configurar minSdk de modo inequívoco.')
gradle.write_text(text)
rules = ROOT / 'android/app/proguard-rules.pro'
shutil.copyfile(ROOT / 'tools/resources/proguard-rules.pro', rules)
if 'proguard-rules.pro' not in text:
    text, count = re.subn(r'(release\s*\{)', r'\1\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")', text, count=1)
    if count != 1:
        raise SystemExit('Release Gradle não localizado. Revise proguardFiles manualmente.')
    gradle.write_text(text)
print('Android configurado: minSdk 24, câmera/internet, sem áudio, armazenamento privado.')
