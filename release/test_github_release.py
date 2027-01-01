#!/usr/bin/env python3
"""Local API simulations for the release draft and finalization protocol."""
from __future__ import annotations

import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from urllib.parse import parse_qs, urlparse
from urllib.request import Request

sys.path.insert(0, str(Path(__file__).parent))
from artifacts import (GateError, PUBLIC_TOOLKIT_TARGETS, expected_files, full_profile_for_tag,
                       manifest_v2, profile_files)
from github_release import (APIError, Client, DOWNLOAD_GUIDE_MARKER, PrivateRedirect,
                            digest, download_guide, finalize, stage)

REPO = '5pecia1/UPeg'
TAG = 'v1.2.3'
COMMIT = 'a' * 40
BUILD = 'b' * 40
BASE = f'https://api.github.com/repos/{REPO}'


class FakeClient:
    def __init__(self):
        self.release = None
        self.assets = []
        self.bytes = {}
        self.tag = None
        self.next_asset_id = 200
        self.patches = 0
        self.uploads = []
        self.deletes = []

    def json(self, method, url, payload=None):
        path = url.removeprefix(BASE)
        if method == 'GET' and path.startswith('/releases?'):
            return [dict(self.release)] if self.release else []
        if method == 'POST' and path == '/releases':
            if self.release:
                raise APIError(422, b'already exists')
            self.release = dict(payload, id=100,
                                upload_url=f'https://uploads.github.com/repos/{REPO}/releases/100/assets{{?name,label}}')
            return dict(self.release)
        if method == 'POST' and path == '/git/refs':
            if self.tag is not None:
                raise APIError(422, b'tag already exists')
            self.tag = payload['sha']
            return {'ref': payload['ref'], 'object': {'type': 'commit', 'sha': self.tag}}
        if method == 'GET' and path.startswith('/releases/') and path.count('/') == 2:
            if path != '/releases/100':
                raise APIError(404, b'not found')
            return dict(self.release)
        if method == 'GET' and path.startswith('/releases/100/assets?'):
            page = int(parse_qs(urlparse(url).query).get('page', ['1'])[0])
            start = (page - 1) * 100
            return [dict(item) for item in self.assets[start:start + 100]]
        if method == 'GET' and path.startswith('/git/ref/tags/'):
            if self.tag is None:
                raise APIError(404, b'not found')
            return {'object': {'type': 'commit', 'sha': self.tag}}
        if method == 'PATCH' and path == '/releases/100':
            self.patches += 1
            self.release.update(payload)
            self.tag = self.release['target_commitish']
            return dict(self.release)
        raise AssertionError((method, url, payload))

    def request(self, method, url, data=None, accept='application/vnd.github+json', content_type=None):
        path = urlparse(url).path.removeprefix(f'/repos/{REPO}')
        if method == 'POST' and path == '/releases/100/assets':
            name = parse_qs(urlparse(url).query)['name'][0]
            asset_id = self.next_asset_id
            self.next_asset_id += 1
            self.assets.append({'id': asset_id, 'name': name, 'size': len(data), 'state': 'uploaded',
                                'digest': 'sha256:' + digest(data)})
            self.bytes[asset_id] = data
            self.uploads.append(name)
            return b'{}'
        if method == 'GET' and path.startswith('/releases/assets/'):
            return self.bytes[int(path.rsplit('/', 1)[1])]
        if method == 'DELETE' and path.startswith('/releases/assets/'):
            asset_id = int(path.rsplit('/', 1)[1])
            self.deletes.append(asset_id)
            self.assets = [item for item in self.assets if item['id'] != asset_id]
            self.bytes.pop(asset_id, None)
            return b''
        raise AssertionError((method, url, data))


class PublicToolkitVersionTest(unittest.TestCase):
    def test_reduced_profiles_are_exact_tag_only_and_omit_windows(self):
        reduced = {'v0.7.13', 'v0.7.15', 'v0.7.16', 'v0.7.17', 'v0.7.18', 'v0.7.19'}
        for tag in ('v0.7.12', 'v0.7.13', 'v0.7.13+build.1', 'v0.7.14',
                    'v0.7.15', 'v0.7.15+build.1', 'v0.7.16',
                    'v0.7.16+build.1', 'v0.7.17', 'v0.7.17+build.1', 'v0.7.18',
                    'v0.7.18+build.1', 'v0.7.19', 'v0.7.19+build.1', 'v0.7.20'):
            with self.subTest(tag=tag):
                windows = tag not in reduced
                self.assertEqual(full_profile_for_tag(tag), 'full' if windows else 'linux-macos')
                files = profile_files(tag[1:], tag, 'public', True)
                self.assertEqual(f'upeg-{tag}-x86_64.msix' in files, windows)
                self.assertEqual(f'upeg-{tag}-x86_64-pc-windows-msvc.zip' in files, windows)
                targets = {target for target in PUBLIC_TOOLKIT_TARGETS
                           if f'toolkits-{target}-catalog.json' in files}
                expected = set(PUBLIC_TOOLKIT_TARGETS)
                if not windows:
                    expected.remove('x86_64-pc-windows-msvc')
                self.assertEqual(targets, expected)
                self.assertIn(f'upeg-{tag}.dmg', files)
                self.assertIn(f'upeg-{tag}-web.tar.gz', files)
                self.assertIn(f'upeg_{tag[1:]}_amd64.deb', files)
                self.assertIn(f'upeg-{tag}-x86_64.AppImage', files)

    def test_v0713_download_guide_lists_macos_and_linux(self):
        tag = 'v0.7.13'
        files = profile_files(tag[1:], tag, 'public', True)
        body = download_guide({'tag': tag, 'version': tag[1:], 'files': [{'name': f} for f in files]})
        self.assertIn('This release has packages for macOS and Linux.', body)
        self.assertIn(f'upeg-{tag}.dmg)', body)
        self.assertIn('upeg-0.7.13-1.x86_64.rpm)', body)
        self.assertNotIn('Windows', body)

    def test_reduced_download_guides_link_windows_users_to_the_previous_full_release(self):
        for tag in ('v0.7.15', 'v0.7.16', 'v0.7.17', 'v0.7.18', 'v0.7.19'):
            with self.subTest(tag=tag):
                files = profile_files(tag[1:], tag, 'public', True)
                body = download_guide({'tag': tag, 'version': tag[1:],
                                       'files': [{'name': name} for name in files]})
                self.assertIn('This release has packages for macOS and Linux.', body)
                self.assertIn('[v0.7.14 downloads](https://github.com/5pecia1/UPeg/releases/tag/v0.7.14)', body)
                self.assertIn(f'upeg-{tag}.dmg)', body)
                self.assertIn(f'upeg_{tag[1:]}_amd64.deb)', body)
                self.assertIn(f'upeg-{tag}-x86_64.AppImage)', body)
                self.assertNotIn(f'upeg-{tag}-x86_64.msix', body)
                self.assertNotIn(f'upeg-{tag}-x86_64-pc-windows-msvc.zip', body)
                self.assertNotIn('toolkits-x86_64-pc-windows-msvc-catalog.json', body)

    def test_download_guide_explains_both_companion_install_paths_for_supported_stable_versions(self):
        for tag, companion_release in (
            ('v0.7.18', False),
            ('v0.7.19', True),
            ('v0.7.19+build.1', False),
            ('v0.7.20', True),
            ('v0.8.0-rc.1', False),
            ('v0.7.2٢', False),
            ('v18446744073709551616.0.0', False),
        ):
            with self.subTest(tag=tag):
                files = profile_files(tag[1:], tag, 'public', True)
                body = download_guide({'tag': tag, 'version': tag[1:],
                                       'files': [{'name': name} for name in files]})
                self.assertEqual('Settings → Command-line tool (CLI)' in body, companion_release)
                self.assertEqual('run `upeg desktop`' in body, companion_release)
                self.assertEqual('Desktop apps are installed separately.' in body, not companion_release)

    def test_v055_public_profile_keeps_the_historical_toolkit_set(self):
        files = expected_files('0.5.5', 'v0.5.5', ['toolkits'])

        for target in PUBLIC_TOOLKIT_TARGETS:
            extension = '.exe.gz' if target == 'x86_64-pc-windows-msvc' else '.gz'
            data_pack = f'toolkits-{target}-data-0.5.5{extension}'
            self.assertNotIn(data_pack, files)
            self.assertNotIn(f'{data_pack}.sha256', files)

    def test_v060_public_profile_includes_the_data_pack_for_every_target(self):
        files = expected_files('0.6.0', 'v0.6.0', ['toolkits'])

        for target in PUBLIC_TOOLKIT_TARGETS:
            with self.subTest(target=target):
                extension = '.exe.gz' if target == 'x86_64-pc-windows-msvc' else '.gz'
                data_pack = f'toolkits-{target}-data-0.6.0{extension}'
                self.assertIn(data_pack, files)
                self.assertIn(f'{data_pack}.sha256', files)

    def test_prerelease_and_build_suffixes_keep_the_same_toolkit_inventory(self):
        for version, has_data in [('0.5.5-rc.1', False), ('0.6.0-rc.1', True),
                                  ('0.6.0+build.1', True), ('0.10.0', True)]:
            with self.subTest(version=version):
                files = expected_files(version, f'v{version}', ['toolkits'])
                data_pack = f'toolkits-x86_64-unknown-linux-gnu-data-{version}.gz'
                self.assertEqual(data_pack in files, has_data)


class ReleaseProtocolTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.files = self.root / 'files'
        self.files.mkdir()
        from artifacts import profile_files
        for name in profile_files('1.2.3', TAG, 'public'):
            (self.files / name).write_bytes(f'contents of {name}\n'.encode())
        self.manifest = self.root / 'release-manifest.json'
        manifest_v2(self.files, self.manifest, TAG, BUILD, 'public')
        self.client = FakeClient()

    def staged(self):
        return stage(self.client, REPO, TAG, COMMIT, self.files, self.manifest)

    def test_stage_finalize_and_replay_identical_release(self):
        result = self.staged()
        self.assertEqual(self.client.tag, COMMIT)
        self.assertEqual(result['manifest_sha256'], digest(self.manifest.read_bytes()))
        self.assertTrue(self.client.release['draft'])
        self.assertEqual(len(self.client.assets), len(list(self.files.iterdir())) + 1)
        self.assertEqual(finalize(self.client, REPO, TAG, COMMIT, result['release_id'],
                                  result['manifest_sha256'])['published'], True)
        self.assertEqual(self.client.patches, 1)
        self.staged()
        finalize(self.client, REPO, TAG, COMMIT, result['release_id'], result['manifest_sha256'])
        self.assertEqual(self.client.patches, 1)
        self.assertEqual(len(self.client.uploads), len(list(self.files.iterdir())) + 1)

    def test_new_draft_guides_gui_and_cli_downloads_from_the_manifest(self):
        rpm = self.files / 'upeg-1.2.3-1.x86_64.rpm'
        rpm.write_bytes(b'RPM package')
        rpm.with_name(rpm.name + '.sha256').write_text(f'{digest(rpm.read_bytes())}  {rpm.name}\n')
        manifest_v2(self.files, self.manifest, TAG, BUILD, 'public', include_rpm=True)
        self.staged()
        body = self.client.release['body']
        self.assertIn('### Desktop app', body)
        self.assertIn('### CLI', body)
        downloads = (
            f'upeg-{TAG}.dmg', f'upeg-{TAG}-x86_64.msix', 'upeg_1.2.3_amd64.deb',
            rpm.name, f'upeg-{TAG}-x86_64.AppImage',
            f'upeg-{TAG}-aarch64-apple-darwin.tar.gz',
            f'upeg-{TAG}-x86_64-unknown-linux-gnu.tar.gz',
            f'upeg-{TAG}-aarch64-unknown-linux-gnu.tar.gz',
            f'upeg-{TAG}-x86_64-pc-windows-msvc.zip',
        )
        for name in downloads:
            with self.subTest(name=name):
                url = f'https://github.com/{REPO}/releases/download/{TAG}/{name}'
                self.assertIn(f']({url})', body)
                self.assertIn(f']({url}.sha256)', body)
        self.assertIn('curl -fsSL https://raw.githubusercontent.com/5pecia1/UPeg/main/install.sh | sh', body)
        self.assertIn('https://github.com/5pecia1/UPeg/blob/main/docs/guides/installation.md', body)
        self.assertIn('[signing requirements]', body)
        self.assertIn('installation.md#windows-desktop)', body)
        self.assertIn('Toolkit automatically', body)
        self.assertIn('release-manifest.json)', body)
        self.assertNotIn(f'upeg-{TAG}-x86_64-apple-darwin.tar.gz', body)
        self.assertNotIn('/toolkits-', body)
        self.assertEqual(body.count(DOWNLOAD_GUIDE_MARKER), 1)

    def test_guide_does_not_link_packages_absent_from_a_linux_manifest(self):
        from artifacts import profile_files
        keep = profile_files('1.2.3', TAG, 'linux')
        for file in self.files.iterdir():
            if file.name not in keep:
                file.unlink()
        manifest_v2(self.files, self.manifest, TAG, BUILD, 'linux')
        self.staged()
        body = self.client.release['body']
        self.assertIn(f'/upeg-{TAG}-aarch64-unknown-linux-gnu.tar.gz)', body)
        for absent in ('.dmg)', '.msix)', '.rpm)', 'apple-darwin.tar.gz)', 'windows-msvc.zip)'):
            self.assertNotIn(absent, body)

    def test_draft_user_notes_survive_resume_and_finalization(self):
        result = self.staged()
        notes = 'Operator notes with intentional formatting.\n\nDo not replace these.\n'
        self.client.release['body'] = notes
        removed = self.client.assets.pop()
        self.client.bytes.pop(removed['id'])
        self.staged()
        self.assertEqual(self.client.release['body'], notes)
        finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
        self.assertEqual(self.client.release['body'], notes)

    def test_published_notes_and_existing_guide_survive_replay(self):
        result = self.staged()
        finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
        notes = f'Operator introduction\n\n{self.client.release["body"]}\nOperator conclusion\n'
        self.client.release['body'] = notes
        self.staged()
        finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
        self.assertEqual(self.client.release['body'], notes)
        self.assertEqual(self.client.release['body'].count(DOWNLOAD_GUIDE_MARKER), 1)
        self.assertEqual(self.client.patches, 1)

    def test_resume_uploads_only_missing_assets(self):
        result = self.staged()
        removed = self.client.assets.pop()
        self.client.bytes.pop(removed['id'])
        uploads = len(self.client.uploads)
        self.assertEqual(self.staged(), result)
        self.assertEqual(len(self.client.uploads), uploads + 1)
        self.assertEqual(self.client.uploads[-1], removed['name'])

    def test_resume_discards_only_incomplete_starter(self):
        self.staged()
        item = self.client.assets[0]
        item.update(state='starter', size=0, digest=None)
        self.client.bytes[item['id']] = b''
        uploads = len(self.client.uploads)
        self.staged()
        self.assertEqual(len(self.client.uploads), uploads + 1)
        self.assertEqual(len(self.client.assets), len(list(self.files.iterdir())) + 1)

    def test_resume_validates_other_assets_before_deleting_an_empty_starter(self):
        self.staged()
        starter, changed = self.client.assets[:2]
        starter.update(state='starter', size=0, digest=None)
        self.client.bytes[starter['id']] = b''
        self.client.bytes[changed['id']] = b'X' * changed['size']
        uploads = list(self.client.uploads)
        with self.assertRaisesRegex(GateError, 'bytes differ'):
            self.staged()
        self.assertEqual(self.client.deletes, [])
        self.assertEqual(self.client.uploads, uploads)

    def test_resume_preserves_nonempty_starter_reservations(self):
        self.staged()
        item = self.client.assets[0]
        item['state'] = 'starter'
        with self.assertRaisesRegex(GateError, 'reservation is not empty'):
            self.staged()
        item['size'] = 0
        with self.assertRaisesRegex(GateError, 'reservation is not empty'):
            self.staged()
        self.assertEqual(self.client.deletes, [])

    def test_resume_rejects_foreign_assets_before_removing_a_starter(self):
        self.staged()
        starter = self.client.assets[0]
        starter.update(state='starter', size=0, digest=None)
        self.client.assets.append({'id': 999, 'name': 'foreign', 'size': 0, 'state': 'starter'})
        with self.assertRaisesRegex(GateError, 'unexpected release assets'):
            self.staged()
        self.assertEqual(self.client.deletes, [])

    def test_resume_rejects_wrong_reported_digest_without_replacing_bytes(self):
        self.staged()
        item = self.client.assets[0]
        item['digest'] = 'sha256:' + '0' * 64
        uploads = list(self.client.uploads)
        with self.assertRaisesRegex(GateError, 'metadata digest differs'):
            self.staged()
        self.assertEqual(self.client.uploads, uploads)
        self.assertEqual(self.client.deletes, [])

    def test_api_digest_may_be_absent_for_legacy_assets(self):
        result = self.staged()
        for item in self.client.assets:
            item.pop('digest')
        self.assertEqual(self.staged(), result)
        self.assertTrue(finalize(self.client, REPO, TAG, COMMIT, 100,
                                 result['manifest_sha256'])['published'])

    def test_finalize_rejects_wrong_reported_manifest_or_payload_digest(self):
        result = self.staged()
        manifest = next(item for item in self.client.assets if item['name'] == 'release-manifest.json')
        payload = next(item for item in self.client.assets if item['name'] != 'release-manifest.json')
        for item in (manifest, payload):
            with self.subTest(name=item['name']):
                original = item['digest']
                item['digest'] = 'sha256:' + '0' * 64
                with self.assertRaisesRegex(GateError, 'metadata digest differs'):
                    finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
                self.assertEqual(self.client.patches, 0)
                item['digest'] = original

    def test_changed_existing_asset_is_rejected(self):
        self.staged()
        item = self.client.assets[0]
        self.client.bytes[item['id']] = b'X' * item['size']
        with self.assertRaisesRegex(GateError, 'bytes differ'):
            self.staged()

    def test_finalize_requires_manifest_hash_and_exact_asset_set(self):
        result = self.staged()
        with self.assertRaisesRegex(GateError, 'manifest digest'):
            finalize(self.client, REPO, TAG, COMMIT, 100, '0' * 64)
        self.client.assets.append({'id': 999, 'name': 'extra', 'size': 1, 'state': 'uploaded'})
        self.client.bytes[999] = b'x'
        with self.assertRaisesRegex(GateError, 'asset set mismatch|asset set differs'):
            finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
        self.assertEqual(self.client.patches, 0)

    def test_wrong_tag_target_is_rejected_before_publish(self):
        result = self.staged()
        self.client.tag = 'c' * 40
        with self.assertRaisesRegex(GateError, 'another commit'):
            finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
        self.assertEqual(self.client.patches, 0)

    def test_missing_tag_blocks_finalization(self):
        result = self.staged()
        self.client.tag = None
        with self.assertRaisesRegex(GateError, 'tag .* missing'):
            finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
        self.assertEqual(self.client.patches, 0)

    def test_existing_published_release_with_missing_tag_is_rejected(self):
        result = self.staged()
        finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])
        self.client.tag = None
        with self.assertRaisesRegex(GateError, 'published release is missing its tag'):
            self.staged()

    def test_target_and_release_id_are_bound(self):
        result = self.staged()
        with self.assertRaisesRegex(GateError, 'HTTP 404'):
            finalize(self.client, REPO, TAG, COMMIT, 101, result['manifest_sha256'])
        self.client.release['target_commitish'] = 'c' * 40
        with self.assertRaisesRegex(GateError, 'target commit'):
            finalize(self.client, REPO, TAG, COMMIT, 100, result['manifest_sha256'])

    def test_public_destination_is_fixed(self):
        with self.assertRaisesRegex(GateError, 'destination'):
            stage(self.client, 'other/repository', TAG, COMMIT, self.files, self.manifest)

    def test_upload_headers_and_cross_host_redirect_token(self):
        class Response(io.BytesIO):
            def __enter__(self):
                return self

            def __exit__(self, *_):
                self.close()

        class Opener:
            def __init__(self):
                self.request = None

            def open(self, request, timeout):
                self.request = request
                return Response(b'{}')

        client = Client('test-token')
        opener = Opener()
        client.opener = opener
        client.request('POST', 'https://uploads.github.com/repos/5pecia1/UPeg/releases/100/assets?name=a',
                       b'asset', content_type='application/octet-stream')
        request = opener.request
        self.assertEqual(request.get_header('Accept'), 'application/vnd.github+json')
        self.assertEqual(request.get_header('Content-type'), 'application/octet-stream')
        self.assertEqual(request.get_header('Authorization'), 'Bearer test-token')
        redirected = PrivateRedirect().redirect_request(
            Request('https://api.github.com/repos/5pecia1/UPeg/releases/assets/1',
                    headers={'Authorization': 'Bearer test-token'}),
            None, 302, 'Found', {}, 'https://release-assets.githubusercontent.com/asset?sig=abc')
        self.assertIsNone(redirected.get_header('Authorization'))


if __name__ == '__main__':
    unittest.main()
