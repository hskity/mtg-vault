#!/usr/bin/env python3
"""Instala as ferramentas do MTG Vault no Linux local, sem sudo."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import shlex
import shutil
import subprocess
import tarfile
import tempfile
import zipfile

FLUTTER_URL = 'https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.44.9-stable.tar.xz'
FLUTTER_SHA = 'a9120fa4a01048bdef438ddc3a2d4b7389662ea98a95db86eeaf10382bc4efcb'
ANDROID_URL = 'https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip'
ANDROID_SHA = '7ec965280a073311c339e571cd5de778b9975026cfcbe79f2b1cdcb1e15317ee'
JDK_URL = 'https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse'


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def run(args, env=None, input_text=None, limit=900):
    subprocess.run(args, env=env, input=input_text, text=True, check=True, timeout=limit)


def download(url, path, sha=None):
    if path.exists() and sha and digest(path) == sha:
        return
    partial = path.with_suffix(path.suffix + '.partial')
    run(['curl', '--fail', '--location', '--show-error', '--retry', '2',
         '--connect-timeout', '30', '--max-time', '1800', '--output', str(partial), url], limit=1900)
    if sha and digest(partial) != sha:
        raise RuntimeError('Checksum inválido: ' + path.name)
    partial.replace(path)


def unpack_tar(archive, destination):
    if not tarfile.is_tarfile(archive):
        raise RuntimeError('O download não é um arquivo TAR válido: ' + archive.name)
    destination.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive) as t:
        # Em Python recente o filtro data também protege links e caminhos.
        if hasattr(tarfile, 'data_filter'):
            t.extractall(destination, filter='data')
        else:
            raise RuntimeError('Use Python com tarfile.data_filter (Python 3.12+ ou versão com backport).')


def is_jdk17(path):
    if not path or not (path / 'bin/javac').is_file():
        return False
    r = subprocess.run([str(path / 'bin/javac'), '-version'], capture_output=True, text=True, timeout=20)
    return r.returncode == 0 and 'javac 17.' in r.stdout + r.stderr


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project', type=Path, help='Diretório real contendo pubspec.yaml; omitir instala somente as ferramentas.')
    parser.add_argument('--tools-dir', type=Path, default=Path.home() / '.local/share/mtg-vault/toolchains')
    args = parser.parse_args()
    if platform.system() != 'Linux' or platform.machine() not in ('x86_64', 'AMD64'):
        parser.error('Este instalador é para Linux x86_64 (como o Dell Latitude).')
    if not shutil.which('curl'):
        parser.error('Instale curl antes de executar.')
    project = args.project.expanduser().resolve() if args.project else None
    if project and not ((project / 'pubspec.yaml').is_file() and (project / 'android').is_dir()):
        parser.error('--project precisa apontar para a raiz do aplicativo Flutter, contendo pubspec.yaml e android/.')
    key = project / 'android/app/development.keystore' if project else None
    key_before = digest(key) if key and key.is_file() else None
    tools = args.tools_dir.expanduser().resolve()
    tools.mkdir(parents=True, exist_ok=True)
    downloads = tools / 'downloads'
    downloads.mkdir(exist_ok=True)

    flutter = tools / 'flutter'
    if not (flutter / 'bin/flutter').exists():
        archive = downloads / 'flutter-3.44.9.tar.xz'
        print('Baixando Flutter 3.44.9 / Dart 3.12.2...', flush=True)
        download(FLUTTER_URL, archive, FLUTTER_SHA)
        with tempfile.TemporaryDirectory(dir=tools) as stage:
            unpack_tar(archive, Path(stage))
            (Path(stage) / 'flutter').rename(flutter)

    # Reutiliza um JDK 17 completo, mas não confunde JRE com JDK.
    candidates = [tools / 'jdk-17']
    if os.environ.get('JAVA_HOME'):
        candidates.append(Path(os.environ['JAVA_HOME']))
    if shutil.which('javac'):
        candidates.append(Path(shutil.which('javac')).resolve().parent.parent)
    jdk = next((p for p in candidates if is_jdk17(p)), None)
    if jdk is None:
        archive = downloads / 'temurin-jdk17.tar.gz'
        print('Baixando JDK Temurin 17 completo...', flush=True)
        download(JDK_URL, archive)
        with tempfile.TemporaryDirectory(dir=tools) as stage:
            unpack_tar(archive, Path(stage))
            roots = [p for p in Path(stage).iterdir() if is_jdk17(p)]
            if len(roots) != 1:
                raise RuntimeError('Não foi encontrado um JDK 17 válido no download.')
            target = tools / 'jdk-17'
            if target.exists():
                raise RuntimeError('Já existe uma pasta jdk-17 inválida; revise-a antes de continuar.')
            roots[0].rename(target)
            jdk = target

    sdk = tools / 'android-sdk'
    command_tools = sdk / 'cmdline-tools/19.0'
    if not (command_tools / 'bin/sdkmanager').exists():
        archive = downloads / 'android-commandlinetools-19.zip'
        print('Baixando Android command-line tools 19.0...', flush=True)
        download(ANDROID_URL, archive, ANDROID_SHA)
        with tempfile.TemporaryDirectory(dir=tools) as stage:
            with zipfile.ZipFile(archive) as z:
                root = Path(stage).resolve()
                for info in z.infolist():
                    if not (root / info.filename).resolve().is_relative_to(root):
                        raise RuntimeError('Caminho inválido no arquivo Android.')
                z.extractall(root)
            command_tools.parent.mkdir(parents=True, exist_ok=True)
            if command_tools.exists():
                raise RuntimeError('Instalação Android parcial existente; revise cmdline-tools/19.0.')
            (Path(stage) / 'cmdline-tools').rename(command_tools)
            for executable in (command_tools / 'bin').iterdir():
                executable.chmod(executable.stat().st_mode | 0o111)
    latest = command_tools.parent / 'latest'
    if not latest.exists() and not latest.is_symlink():
        latest.symlink_to('19.0', target_is_directory=True)

    env = os.environ.copy()
    settings = {'FLUTTER_ROOT': str(flutter), 'JAVA_HOME': str(jdk),
                'ANDROID_HOME': str(sdk), 'ANDROID_SDK_ROOT': str(sdk),
                'CI': 'true', 'FLUTTER_SUPPRESS_ANALYTICS': 'true',
                'PUB_CACHE': str(tools / 'pub-cache'),
                'GRADLE_USER_HOME': str(tools / 'gradle-cache')}
    env.update(settings)
    prefix = ':'.join(str(p) for p in [flutter / 'bin', jdk / 'bin', command_tools / 'bin', sdk / 'platform-tools'])
    env['PATH'] = prefix + ':' + env.get('PATH', '')
    activation = tools / 'ativar_ambiente.sh'
    activation.write_text('\n'.join('export ' + k + '=' + shlex.quote(v) for k, v in settings.items()) +
                          '\nexport PATH=' + shlex.quote(prefix) + ':"$PATH"\n')

    sdkmanager = str(command_tools / 'bin/sdkmanager')
    print('Instalando Android SDK 36, build-tools e NDK; aceitando licenças Android...', flush=True)
    run([sdkmanager, '--sdk_root=' + str(sdk), 'platform-tools', 'platforms;android-36',
         'build-tools;36.0.0', 'ndk;28.2.13676358'], env, 'y\n' * 100, limit=1800)
    run([sdkmanager, '--sdk_root=' + str(sdk), '--licenses'], env, 'y\n' * 100, limit=300)
    run([str(jdk / 'bin/javac'), '-version'], env)
    version = subprocess.run([str(flutter / 'bin/flutter'), '--version'], env=env,
                             text=True, capture_output=True, check=True, timeout=300)
    print(version.stdout)
    if 'Flutter 3.44.9' not in version.stdout or 'Dart 3.12.2' not in version.stdout:
        raise RuntimeError('Versões existentes do Flutter/Dart diferentes das solicitadas.')

    if project:
        properties = project / 'android/local.properties'
        previous = properties.read_text().splitlines() if properties.exists() else []
        updated = [line for line in previous if line.split('=', 1)[0] not in ('sdk.dir', 'flutter.sdk')]
        # Escape de Java properties para caminhos Linux contendo espaços/símbolos.
        def prop(value):
            return str(value).replace('\\', '\\\\').replace(' ', '\\ ').replace(':', '\\:').replace('=', '\\=').replace('#', '\\#').replace('!', '\\!')
        updated.extend(['sdk.dir=' + prop(sdk), 'flutter.sdk=' + prop(flutter)])
        if properties.exists():
            backup = properties.with_name('local.properties.antes-do-setup')
            if not backup.exists():
                shutil.copy2(properties, backup)
        properties.write_text('\n'.join(updated) + '\n')
        if key_before and digest(key) != key_before:
            raise RuntimeError('A chave de assinatura mudou inesperadamente.')
        print('local.properties atualizado. Código, checkpoint e chave de assinatura preservados.')
    print('\nInstalação concluída neste computador. Para ativar:\nsource ' + shlex.quote(str(activation)))
    if project:
        print('cd ' + shlex.quote(str(project)) + '\nflutter pub get\npython3 tools/check_android_plugins.py\nflutter analyze --no-pub')
    print('Nenhum APK compilado. A instalação não aplica correções do scanner.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, subprocess.SubprocessError, tarfile.TarError, zipfile.BadZipFile) as exc:
        raise SystemExit('Setup interrompido: ' + str(exc))
