from pathlib import Path
import os, re, subprocess, tempfile
root = Path(__file__).resolve().parents[2]
out = Path(tempfile.mkdtemp(prefix='gamelog-benchmark-'))
dev = Path(os.environ.get('DEVELOPER_DIR', str(Path.home() / 'Downloads/Xcode-beta.app/Contents/Developer')))
header = (root / 'Scripts/DataSmokeTest/main.swift').read_text().split('import AppKit', 1)[0]
sources = [root / p for p in dict.fromkeys(re.findall(r'(?:Scripts|GameLog)/[\w/+.-]+\.swift', header)) if not p.endswith('DataSmokeTest/main.swift')]
sources += [root / f'GameLog/Support/{n}.swift' for n in ['BackupDirty', 'StoreLocation', 'CollectorCurrency', 'AtomicFile', 'NumericInput', 'BackupValidation', 'LibraryIOGate']]
sources += [root / 'Scripts/LibraryBenchmark/main.swift']
cmd = [str(dev / 'Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc'), '-O', '-sdk', str(dev / 'Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'), '-plugin-path', str(dev / 'Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins'), '-o', str(out / 'bench')] + list(map(str, dict.fromkeys(sources)))
env = dict(os.environ, DEVELOPER_DIR=str(dev), CFFIXED_USER_HOME=str(out), GAMELOG_TEST_MODE='1')
subprocess.run(cmd, cwd=root, env=env, check=True)
subprocess.run([str(out / 'bench')], cwd=root, env=env, check=True)
