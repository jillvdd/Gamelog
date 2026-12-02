from pathlib import Path
import os, re, subprocess, sys, tempfile
root = Path(__file__).resolve().parents[2]

def _resolve_developer_dir():
    env_dir = os.environ.get('DEVELOPER_DIR')
    if env_dir:
        return Path(env_dir)
    candidates = []
    try:
        selected = subprocess.check_output(['xcode-select', '-p'], text=True, stderr=subprocess.DEVNULL).strip()
        if selected:
            candidates.append(Path(selected))
    except (subprocess.SubprocessError, OSError):
        pass
    candidates.append(Path('/Applications/Xcode.app/Contents/Developer'))
    candidates.append(Path.home() / 'Downloads/Xcode-beta.app/Contents/Developer')
    chosen = next((p for p in candidates if (p / 'Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc').exists()), None)
    if chosen is None:
        raise RuntimeError('No valid Xcode Developer directory found; set DEVELOPER_DIR.')
    return chosen

if sys.argv[1:] == ['--help']:
    print('Usage: python3 Scripts/LibraryBenchmark/run.py')
    print('Measures search and sorting in synthetic libraries of 1,000 and 10,000 games.')
    raise SystemExit(0)

dev = _resolve_developer_dir()
header = (root / 'Scripts/DataSmokeTest/main.swift').read_text().split('import AppKit', 1)[0]
sources = [root / p for p in dict.fromkeys(re.findall(r'(?:Scripts|GameLog)/[\w/+.-]+\.swift', header)) if not p.endswith('DataSmokeTest/main.swift')]
sources += [root / f'GameLog/Support/{n}.swift' for n in ['BackupDirty', 'StoreLocation', 'CollectorCurrency', 'AtomicFile', 'NumericInput', 'BackupValidation', 'LibraryIOGate', 'MediaStore', 'BoundedImageDownload']]
sources += [root / 'Scripts/LibraryBenchmark/main.swift']
with tempfile.TemporaryDirectory(prefix='gamelog-benchmark-') as temporary:
    out = Path(temporary)
    cmd = [str(dev / 'Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc'), '-O', '-j', '4', '-sdk', str(dev / 'Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'), '-plugin-path', str(dev / 'Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins'), '-o', str(out / 'bench')] + list(map(str, dict.fromkeys(sources)))
    env = dict(os.environ, DEVELOPER_DIR=str(dev), CFFIXED_USER_HOME=str(out), GAMELOG_TEST_MODE='1')
    subprocess.run(cmd, cwd=root, env=env, check=True)
    subprocess.run([str(out / 'bench')], cwd=root, env=env, check=True)
