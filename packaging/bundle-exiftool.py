#!/usr/bin/env python3
"""Stage and smoke the pinned ExifTool distribution for native releases."""

import argparse
import json
import os
import platform
import shutil
import subprocess
import tarfile
import tempfile
import xml.etree.ElementTree as ET
import zipfile
from hashlib import sha256
from pathlib import Path, PurePosixPath, PureWindowsPath
from urllib.parse import urljoin, urlparse
from urllib.request import url2pathname

ROOT = Path(__file__).resolve().parents[1]
VERSION = '13.64'
EXIFTOOL_TAR = f'Image-ExifTool-{VERSION}.tar.gz'
EXIFTOOL_ZIP = f'exiftool-{VERSION}_64.zip'
PERL = 'perl-5.42.2'
PERL_TAR = PERL + '.tar.xz'
# SourceForge rotates older builds out. Only the source tarball is on MacPorts.
SOURCEFORGE = 'https://downloads.sourceforge.net/project/exiftool/'
MACPORTS = 'https://distfiles.macports.org/perl5/'
EXIFTOOL_ARCHIVE = 'https://exiftool.org/old_versions/'
CPAN = 'https://www.cpan.org/src/5.0/'
# Published checksums: https://exiftool.org/old_versions/checksums-13.64.txt
# and https://www.cpan.org/src/5.0/perl-5.42.2.tar.xz.sha256.txt.
DOWNLOADS = {
    EXIFTOOL_TAR: (
        (SOURCEFORGE, MACPORTS, EXIFTOOL_ARCHIVE),
        'dcb9f6be1f6705ee826a92d1522e3fec1d0b3749cdc061b03c46873d5fe204fc',
    ),
    EXIFTOOL_ZIP: (
        (SOURCEFORGE, EXIFTOOL_ARCHIVE),
        '72c29c44d1e860eebcaefa71692d979af9858fe9a6d7d791a5e7f1dac77804af',
    ),
    PERL_TAR: ((CPAN,), '0a585eeb9e363c0f80482ddb3571625250c2c86aeb408853e8ea50805cfb14bb'),
}
CACHE = ROOT / 'target' / 'exiftool'

LINUX_WRAPPER = """#!/bin/sh
set -eu
here=${0%/*}
exec "$here/perl/bin/perl" "$here/source/exiftool" "$@"
"""

MACOS_WRAPPER = """#!/bin/sh
set -eu
here=${0%/*}
exec /usr/bin/perl "$here/source/exiftool" "$@"
"""


def download(name):
    sources, digest = DOWNLOADS[name]
    CACHE.mkdir(parents=True, exist_ok=True)
    archive = CACHE / name
    if not archive.is_file():
        with tempfile.TemporaryDirectory(dir=CACHE) as staging:
            temp = Path(staging) / name
            for index, source in enumerate(sources):
                try:
                    subprocess.run([
                        'curl', '--fail', '--silent', '--show-error', '--location',
                        '--proto', '=https', '--proto-redir', '=https', '--retry', '3',
                        '--connect-timeout', '15', '--max-time', '300',
                        '--output', str(temp), source + name,
                    ], check=True)
                    break
                except subprocess.CalledProcessError:
                    if index == len(sources) - 1:
                        raise
                    temp.unlink(missing_ok=True)
            if sha256(temp.read_bytes()).hexdigest() != digest:
                raise RuntimeError(f'{name} does not match the pinned SHA-256')
            temp.replace(archive)
    if sha256(archive.read_bytes()).hexdigest() != digest:
        raise RuntimeError(f'{archive} does not match the pinned SHA-256')
    return archive


def extract_tar(archive, work):
    # Python 3.10.12+ supports the data filter through security backports.
    with tarfile.open(archive) as source:
        source.extractall(work, filter='data')


def extract_exiftool_source(archive, work):
    if callable(getattr(tarfile, 'data_filter', None)):
        extract_tar(archive, work)
        return

    # Older macOS Python lacks tarfile's data filter. Only the pinned upstream
    # source archive may use this path, and only the files needed to stage it.
    if archive.name != EXIFTOOL_TAR or sha256(archive.read_bytes()).hexdigest() != DOWNLOADS[EXIFTOOL_TAR][1]:
        raise RuntimeError('Unverified ExifTool source archive')
    root = EXIFTOOL_TAR.removesuffix('.tar.gz')
    seen = set()
    with tarfile.open(archive) as source:
        for member in source:
            path = PurePosixPath(member.name)
            if path.is_absolute() or '..' in path.parts or not path.parts or path.parts[0] != root:
                raise RuntimeError(f'Unsafe ExifTool archive path: {member.name}')
            relative = path.parts[1:]
            if not relative or (relative[0] not in ('exiftool', 'README', 'lib')):
                continue
            if relative[0] != 'lib' and len(relative) != 1:
                raise RuntimeError(f'Unsafe ExifTool archive entry: {member.name}')
            if path in seen or not (member.isdir() or member.isfile()):
                raise RuntimeError(f'Unsafe ExifTool archive entry: {member.name}')
            seen.add(path)
            destination = work.joinpath(*path.parts)
            if member.isdir():
                destination.mkdir(parents=True, exist_ok=True)
            else:
                destination.parent.mkdir(parents=True, exist_ok=True)
                with source.extractfile(member) as contents, destination.open('xb') as output:
                    shutil.copyfileobj(contents, output)


def linux_perl(work):
    archive = download(PERL_TAR)
    runtime = CACHE / f'{PERL}-{platform.machine()}-relocatable'
    if not runtime.is_dir():
        extract_tar(archive, work)
        source = work / PERL
        install_root = work / 'perl-install'
        prefix = install_root / 'opt' / 'upeg-perl'
        log = work / 'perl-build.log'
        print(f'Building the {PERL} runtime for {platform.machine()}', flush=True)
        with log.open('wb') as output:
            try:
                for command in (
                    ['sh', 'Configure', '-des', '-Dprefix=/opt/upeg-perl', '-Duserelocatableinc',
                     '-Dlibswanted=m dl pthread c', '-Ud_crypt',
                     '-Dnoextensions=DB_File GDBM_File NDBM_File ODBM_File'],
                    ['make', f'-j{min(os.cpu_count() or 1, 12)}'],
                    ['make', 'install', f'DESTDIR={install_root}'],
                ):
                    subprocess.run(command, cwd=source, stdout=output,
                                   stderr=subprocess.STDOUT, check=True)
            except subprocess.CalledProcessError:
                print('\n'.join(log.read_text(errors='replace').splitlines()[-50:]), flush=True)
                raise
        # Keep the interpreter and module tree. Build headers, static developer
        # library, CPAN utilities and manpages are unnecessary at runtime.
        prepared = work / 'perl-runtime'
        (prepared / 'bin').mkdir(parents=True)
        shutil.copy2(prefix / 'bin' / 'perl', prepared / 'bin')
        shutil.copytree(prefix / 'lib', prepared / 'lib',
                        ignore=shutil.ignore_patterns('CORE', 'perllocal.pod', '.packlist'))
        third_party = prepared / 'third-party'
        third_party.mkdir()
        for name, location in (
            ('bzip2-LICENSE', 'cpan/Compress-Raw-Bzip2/bzip2-src/LICENSE'),
            ('ExtUtils-CBuilder-LICENSE', 'dist/ExtUtils-CBuilder/LICENSE'),
        ):
            shutil.copy2(source / location, third_party / name)
        zlib_header = source / 'cpan/Compress-Raw-Zlib/zlib-src/zlib.h'
        zlib_notice = zlib_header.read_text().split('*/', 1)[0]
        (third_party / 'zlib-NOTICE').write_text(zlib_notice + '*/\n')
        shutil.copy2(archive, prepared)
        for name in ('Artistic', 'Copying', 'README'):
            shutil.copy2(source / name, prepared)
        try:
            prepared.rename(runtime)
        except OSError:
            if not runtime.is_dir():
                raise
    return runtime


def probe_image(directory):
    # A valid one-pixel grayscale PNG with EXIF orientation 6.
    # The filename exercises spaces and Unicode on each native platform.
    image = directory / 'metadata café.png'
    image.write_bytes(bytes.fromhex(
        '89504e470d0a1a0a 0000000d49484452000000010000000108000000003a7e9b55 '
        '0000001a6558496649492a0008000000010012010300010000000600000000000000b7481129 '
        '0000000a49444154789c63f80700010000ff68b0c082 0000000049454e44ae426082'
    ))
    return image


def check(bundle):
    launcher = bundle / ('exiftool.exe' if os.name == 'nt' else 'exiftool')
    # Use a clean environment like the native host. Absolute paths permit the
    # exercise with no PATH, ExifTool or Perl supplied by the build account.
    env = {key: os.environ[key] for key in ('SystemRoot', 'WINDIR', 'TEMP', 'TMP')
           if os.name == 'nt' and key in os.environ}
    if subprocess.check_output([launcher, '-config', '', '-ver'], env=env,
                               text=True, timeout=30).strip() != VERSION:
        raise RuntimeError(f'{launcher} reports an unexpected version')
    if not (bundle / 'Artistic').is_file() or not (bundle / 'README-redistribution.txt').is_file():
        raise RuntimeError(f'{bundle} is missing ExifTool attribution or license')
    if os.name == 'nt' and not (bundle / 'exiftool_files' / 'Licenses_Strawberry_Perl.zip').is_file():
        raise RuntimeError(f'{bundle} is missing the Windows runtime licenses')
    if platform.system() == 'Linux':
        for name in ('Artistic', 'Copying', PERL_TAR):
            if not (bundle / 'perl' / name).is_file():
                raise RuntimeError(f'{bundle} is missing Linux Perl redistribution material: {name}')
    with tempfile.TemporaryDirectory() as temporary:
        image = probe_image(Path(temporary))
        # The Windows UTF-8 filename argument file is the same mechanism used
        # by packaged UPeg. Other platforms can pass native paths directly.
        args = [str(image)]
        if os.name == 'nt':
            argfile = image.with_name('args.txt')
            argfile.write_text(str(image) + '\n', encoding='utf-8')
            args = ['-charset', 'filename=UTF8', '-@', str(argfile)]
        orientation = subprocess.check_output(
            [launcher, '-config', '', '-s3', '-Orientation#', *args],
            env=env, text=True, timeout=30,
        )
        if orientation.strip() != '6':
            raise RuntimeError(f'{launcher} could not read the probe EXIF orientation')


def stage(bundle):
    if bundle.name != 'exiftool' or bundle.is_symlink():
        raise RuntimeError('The stage destination must be a directory named exiftool')
    if bundle.exists() and not (bundle / 'README-redistribution.txt').is_file():
        raise RuntimeError(f'Refusing to replace an unmanaged destination: {bundle}')
    bundle.parent.mkdir(parents=True, exist_ok=True)
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=CACHE) as temporary:
        work = Path(temporary)
        # The destination probe gets a path containing spaces on every platform.
        with tempfile.TemporaryDirectory(prefix='upeg exiftool ', dir=bundle.parent) as staging:
            output = Path(staging) / 'exiftool'
            if os.name == 'nt':
                with zipfile.ZipFile(download(EXIFTOOL_ZIP)) as archive:
                    archive.extractall(work)
                shutil.move(work / f'exiftool-{VERSION}_64', output)
                (output / 'exiftool(-k).exe').rename(output / 'exiftool.exe')
                with zipfile.ZipFile(output / 'exiftool_files' / 'Licenses_Strawberry_Perl.zip') as licenses:
                    (output / 'Artistic').write_bytes(licenses.read('perl/Artistic'))
            else:
                extract_exiftool_source(download(EXIFTOOL_TAR), work)
                source = work / EXIFTOOL_TAR.removesuffix('.tar.gz')
                (output / 'source').mkdir(parents=True)
                shutil.copy2(source / 'exiftool', output / 'source')
                shutil.copytree(source / 'lib', output / 'source' / 'lib')
                shutil.copy2(source / 'README', output / 'README-ExifTool.txt')
                if platform.system() == 'Linux':
                    shutil.copytree(linux_perl(work), output / 'perl')
                    wrapper = LINUX_WRAPPER
                elif platform.system() == 'Darwin':
                    # Apple ships /usr/bin/perl on supported releases, including
                    # macOS 26. Verify both slices used by the universal app.
                    arches = subprocess.check_output(
                        ['/usr/bin/lipo', '-archs', '/usr/bin/perl'], text=True,
                    ).split()
                    if 'x86_64' not in arches:
                        raise RuntimeError('The system Perl must support Intel')
                    if platform.machine() == 'arm64' and not {'arm64', 'arm64e'}.intersection(arches):
                        raise RuntimeError('The system Perl must support Apple Silicon')
                    wrapper = MACOS_WRAPPER
                else:
                    raise RuntimeError(f'Unsupported host {platform.system()}')
                (output / 'exiftool').write_text(wrapper, encoding='ascii')
                (output / 'exiftool').chmod(0o755)
                shutil.copy2(ROOT / 'packaging' / 'exiftool-Artistic', output / 'Artistic')
            shutil.copy2(ROOT / 'packaging' / 'exiftool-redistribution.txt',
                         output / 'README-redistribution.txt')
            check(output)
            if not bundle.exists():
                output.rename(bundle)
                return
            if bundle.is_symlink() or not (bundle / 'README-redistribution.txt').is_file():
                raise RuntimeError(f'Refusing to replace an unmanaged destination: {bundle}')
            previous = Path(staging) / 'previous'
            bundle.rename(previous)
            try:
                output.rename(bundle)
            except OSError:
                previous.rename(bundle)
                raise


def check_cli_metadata(host, packs):
    with tempfile.TemporaryDirectory(prefix='upeg metadata probe ') as temporary:
        work = Path(temporary)
        image = probe_image(work)
        if not (packs / 'catalog.json').is_file():
            catalogs = list(packs.glob('toolkits-*-catalog.json'))
            if len(catalogs) != 1:
                raise RuntimeError(f'{packs} must contain one native toolkit catalog')
            local = work / 'packs'
            shutil.copytree(packs, local)
            shutil.copy2(catalogs[0], local / 'catalog.json')
            packs = local
        env = os.environ.copy()
        env.pop('UPEG_EXIFTOOL_DIR', None)
        env.update(
            UPEG_PROJECT_MANIFEST_PATH='off',
            UPEG_TOOLKIT_LOCAL_DIR=str(packs),
            UPEG_TOOLKIT_CACHE_DIR=str(work / 'cache'),
            UPEG_TOOLKIT_CATALOG_URL='http://127.0.0.1:9/local',
        )
        output = subprocess.run(
            [host, 'call', '--local', 'media.file_metadata', '--json', '-a', f'input=@{image}'],
            env=env, text=True, encoding='utf-8', capture_output=True, timeout=120,
        )
        if output.returncode:
            raise RuntimeError(f'{host} failed the File Metadata probe: {output.stderr}{output.stdout}')
        response = json.loads(output.stdout)
        result = next((entry['value'] for entry in response['outputs'] if entry['id'] == 'result'), {})
        if (not response.get('ok') or result.get('file', {}).get('name') != image.name
                or result.get('file', {}).get('file_type') != 'PNG'
                or result.get('summary', {}).get('orientation') != 6
                or result.get('tags', {}).get('IFD0', {}).get('Orientation') != 6):
            raise RuntimeError(f'{host} returned unexpected File Metadata output: {response}')


def check_dmg(archive):
    with tempfile.TemporaryDirectory(prefix='upeg packaged exiftool ') as temporary:
        mount = Path(temporary) / 'application'
        mount.mkdir()
        subprocess.run(['hdiutil', 'attach', '-readonly', '-nobrowse', '-noautoopen', '-mountpoint',
                        str(mount), str(archive)], check=True, capture_output=True)
        try:
            app = mount / 'upeg.app'
            if app.is_symlink() or not app.is_dir():
                raise RuntimeError(f'{archive} must contain the upeg.app bundle')
            subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
            check(app / 'Contents' / 'Resources' / 'exiftool')
        finally:
            subprocess.run(['hdiutil', 'detach', str(mount)], check=True, capture_output=True)


def unpack_msix(archive, work):
    # MSIX is an OPC package: ZIP entry names can be URI-escaped. MakeAppx
    # restores the installed names, including DLLs containing plus signs.
    config = ROOT / 'flutter_app' / '.dart_tool' / 'package_config.json'
    packages = json.loads(config.read_text(encoding='utf-8'))['packages']
    roots = [package['rootUri'] for package in packages if package['name'] == 'msix']
    if len(roots) != 1:
        raise RuntimeError('The resolved Flutter packages must contain exactly one msix package')
    uri = urlparse(urljoin(config.as_uri(), roots[0].rstrip('/') + '/'))
    if uri.scheme != 'file' or uri.netloc not in ('', 'localhost'):
        raise RuntimeError('The msix package root must be a local file URI')
    tool = Path(url2pathname(uri.path)) / 'lib' / 'assets' / 'MSIX-Toolkit' / 'Redist.x64' / 'MakeAppx.exe'
    if not tool.is_file():
        raise RuntimeError(f'MakeAppx.exe missing from resolved msix package: {tool}')
    subprocess.run([str(tool), 'unpack', '/p', str(archive.resolve()), '/d', str(work), '/o'],
                   check=True)


def check_archive(archive, packs=None):
    if archive.suffix == '.dmg':
        if packs is not None:
            raise RuntimeError('The CLI smoke test requires a standalone CLI archive')
        check_dmg(archive)
        return
    with tempfile.TemporaryDirectory(prefix='upeg packaged exiftool ') as temporary:
        work = Path(temporary)
        if archive.suffix == '.msix':
            unpack_msix(archive, work)
        elif archive.suffix == '.zip':
            with zipfile.ZipFile(archive) as source:
                source.extractall(work)
        else:
            extract_tar(archive, work)
        if archive.suffix == '.msix':
            manifest = ET.parse(work / 'AppxManifest.xml')
            executables = []
            for app in manifest.findall('./{*}Applications/{*}Application'):
                entry = PureWindowsPath(app.attrib.get('Executable', ''))
                if entry.name.lower() == 'upeg.exe' and not entry.anchor and '..' not in entry.parts:
                    executables.append(work.joinpath(*entry.parts))
            if len(executables) != 1:
                raise RuntimeError(f'{archive} must declare one UPeg executable in AppxManifest.xml')
            host = executables[0]
        else:
            extension = '.zip' if archive.suffix == '.zip' else '.tar.gz'
            binary = 'upeg.exe' if archive.suffix == '.zip' else 'upeg'
            host = work / archive.name.removesuffix(extension) / binary
        bundle = host.parent / 'exiftool'
        if host.is_symlink() or not host.is_file() or bundle.is_symlink() or not bundle.is_dir():
            raise RuntimeError(f'{archive} must place the ExifTool bundle beside {host.relative_to(work)}')
        check(bundle)
        if packs is not None:
            if archive.suffix == '.msix':
                raise RuntimeError('The CLI smoke test requires a standalone CLI archive')
            check_cli_metadata(host, packs)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('stage', 'check', 'check-archive'))
    parser.add_argument('path', type=Path)
    parser.add_argument('--toolkit-packs', type=Path, help='exercise a CLI archive with local native packs')
    args = parser.parse_args()
    if args.action == 'check-archive':
        check_archive(args.path.absolute(), args.toolkit_packs and args.toolkit_packs.absolute())
    elif args.toolkit_packs is not None:
        parser.error('--toolkit-packs requires check-archive')
    else:
        {'stage': stage, 'check': check}[args.action](args.path.absolute())
