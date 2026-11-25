#!/usr/bin/env python3
"""Fresh Release builds and verified packages. Never overwrites or publishes.

Run after committing and tagging the source tree: python3 Scripts/package_release.py
--work selects a new directory for build logs and verification evidence.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--work', type=Path)
    parser.add_argument('--output', type=Path, default=ROOT / 'dist')
    args = parser.parse_args()
    work = (args.work or Path(tempfile.mkdtemp(prefix='GameLog-release-'))).resolve()
    work.mkdir(parents=True, exist_ok=True)
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    versions = re.findall(r'MARKETING_VERSION = "(beta [0-9]+\.[0-9]+)";', (ROOT / 'GameLog.xcodeproj/project.pbxproj').read_text())
    assert len(versions) == 4 and len(set(versions)) == 1, 'build configurations disagree'
    version = versions[0]
    number = version.split()[1]
    basename = 'GameLog-beta-' + number
    assert not any((output / f'{basename}.{suffix}').exists() for suffix in ('dmg', 'ipa')), 'release already exists'
    assert not subprocess.check_output(['git', 'status', '--porcelain'], cwd=ROOT, text=True).strip(), 'commit source first'
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    tag = subprocess.check_output(['git', 'describe', '--tags', '--exact-match', 'HEAD'], cwd=ROOT, text=True).strip()
    assert tag == 'beta-v' + number, 'matching local version tag required'
    developer = os.environ.get('DEVELOPER_DIR')
    if not developer:
        candidates = []
        try:
            selected = subprocess.check_output(['xcode-select', '-p'], text=True, stderr=subprocess.DEVNULL).strip()
            if selected:
                candidates.append(Path(selected))
        except (subprocess.SubprocessError, OSError):
            pass
        candidates.append(Path('/Applications/Xcode.app/Contents/Developer'))
        candidates.append(Path.home() / 'Downloads/Xcode-beta.app/Contents/Developer')
        chosen = next(
            (p for p in candidates if (p / 'Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc').exists() and (p / 'usr/bin/xcodebuild').exists()),
            None,
        )
        if chosen is None:
            raise RuntimeError('No valid Xcode Developer directory found; set DEVELOPER_DIR.')
        developer = str(chosen)
    env = dict(os.environ, DEVELOPER_DIR=developer)

    def run(label, command, cwd=ROOT, allow_failure=False):
        process = subprocess.run(command, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        (work / (label + '.log')).write_bytes(process.stdout)
        if process.returncode and not allow_failure:
            raise RuntimeError(f'{label} failed: {work / (label + ".log")}')
        return process

    def build(platform):
        derived = work / ('build-' + platform)
        assert not derived.exists(), 'fresh derived-data directory required'
        command = ['xcodebuild', '-project', 'GameLog.xcodeproj', '-configuration', 'Release', '-derivedDataPath', str(derived)]
        if platform == 'mac':
            command += ['-scheme', 'GameLog', '-destination', 'generic/platform=macOS',
                        'ARCHS=arm64 x86_64', 'ONLY_ACTIVE_ARCH=NO', 'CODE_SIGN_IDENTITY=-']
        else:
            command += ['-scheme', 'GameLog-iOS', '-destination', 'generic/platform=iOS',
                        'CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO', 'CODE_SIGN_IDENTITY=']
        run('build-' + platform, command + ['build'])
        print(platform + ': RELEASE BUILD SUCCEEDED', flush=True)

    with ThreadPoolExecutor(max_workers=2) as pool:
        list(pool.map(build, ('mac', 'ios')))
    mac_app = work / 'build-mac/Build/Products/Release/GameLog.app'
    ios_app = work / 'build-ios/Build/Products/Release-iphoneos/GameLog.app'
    mac_stage = work / 'dmg-stage'
    payload = work / 'ipa-stage/Payload'
    mac_stage.mkdir()
    payload.mkdir(parents=True)
    run('stage-mac', ['ditto', str(mac_app), str(mac_stage / 'GameLog.app')])
    run('stage-ios', ['ditto', str(ios_app), str(payload / 'GameLog.app')])
    (mac_stage / 'Applications').symlink_to('/Applications')
    dmg = work / (basename + '.dmg')
    ipa = work / (basename + '.ipa')
    run('make-dmg', ['hdiutil', 'create', '-fs', 'HFS+', '-volname', 'GameLog ' + version,
                     '-srcfolder', str(mac_stage), '-format', 'UDZO', str(dmg)])
    run('make-ipa', ['zip', '-qry', str(ipa), 'Payload'], cwd=payload.parent)
    run('verify-dmg-image', ['hdiutil', 'verify', str(dmg)])
    run('verify-ipa-archive', ['unzip', '-t', str(ipa)])
    unpack = work / 'ipa-verify'
    run('unpack-ipa', ['ditto', '-x', '-k', str(ipa), str(unpack)])
    mount = work / 'dmg-mount'
    mount.mkdir()
    run('mount-dmg', ['hdiutil', 'attach', '-readonly', '-nobrowse', '-mountpoint', str(mount), str(dmg)])
    report = {'version': version, 'commit': commit, 'tag': tag, 'packages': {}}

    def verify_app(platform, app):
        info = plistlib.loads((app / ('Contents/Info.plist' if platform == 'mac' else 'Info.plist')).read_bytes())
        binary = app / ('Contents/MacOS/GameLog' if platform == 'mac' else 'GameLog')
        arches = run('architectures-' + platform, ['lipo', '-archs', str(binary)]).stdout.decode().split()
        assert info['CFBundleShortVersionString'] == version
        assert info['CFBundleIdentifier'] == 'com.abcleg.GameLog'
        assert set(arches) == ({'arm64', 'x86_64'} if platform == 'mac' else {'arm64'})
        assert info['DTPlatformName'] == ('macosx' if platform == 'mac' else 'iphoneos')
        minimum = info.get('LSMinimumSystemVersion', info.get('MinimumOSVersion'))
        assert minimum == ('14.0' if platform == 'mac' else '18.0')
        content = binary.read_bytes()
        for marker in (b'--gamelog-test-root', b'--gamelog-test-reject-save', b'MemorySecurity'):
            assert marker not in content, 'test hook in Release'
        assert b'GameLog-import-transaction.json' in content, 'missing recovery journal'
        platform_info = run('build-platform-' + platform, ['xcrun', 'vtool', '-show-build', str(binary)]).stdout.decode()
        assert re.search(r'platform\s+' + ('MACOS' if platform == 'mac' else 'IOS') + r'\b', platform_info)
        assert 'IOSSIMULATOR' not in platform_info
        signature = run('signature-' + platform, ['codesign', '-dv', '--verbose=4', str(app)], allow_failure=True)
        if platform == 'mac':
            assert signature.returncode == 0 and b'Signature=adhoc' in signature.stdout
            run('verify-signature-mac', ['codesign', '--verify', '--deep', '--strict', str(app)])
        else:
            assert signature.returncode != 0 and b'not signed at all' in signature.stdout
            assert not list(app.rglob('_CodeSignature'))
        return {'architectures': arches, 'sdk': info['DTSDKName'], 'xcodeBuild': info['DTXcodeBuild'],
                'minimumOS': minimum, 'signature': 'adhoc, verified' if platform == 'mac' else 'unsigned device binary'}

    try:
        assert (mount / 'Applications').is_symlink() and os.readlink(mount / 'Applications') == '/Applications'
        report['mac'] = verify_app('mac', mount / 'GameLog.app')
        report['ios'] = verify_app('ios', unpack / 'Payload/GameLog.app')
    finally:
        run('unmount-dmg', ['hdiutil', 'detach', str(mount)])
    for path in (dmg, ipa):
        with path.open('rb') as stream:
            digest = hashlib.file_digest(stream, 'sha256').hexdigest()
        staging = output / ('.' + path.name + '.tmp')
        shutil.copy2(path, staging)
        with staging.open('rb') as stream:
            assert hashlib.file_digest(stream, 'sha256').hexdigest() == digest
        staging.rename(output / path.name)
        report['packages'][path.name] = {'bytes': path.stat().st_size, 'sha256': digest}
    notes = output / 'release-notes'
    notes.mkdir(exist_ok=True)
    (notes / ('verification-' + number + '.json')).write_text(json.dumps(report, indent=2) + '\n')
    (notes / ('SHA256SUMS-' + number)).write_text(''.join(f'{v["sha256"]}  {k}\n' for k, v in report['packages'].items()))
    print(json.dumps(report, indent=2), flush=True)


if __name__ == '__main__':
    main()
