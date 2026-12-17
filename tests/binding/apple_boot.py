import hashlib
import os
from pathlib import Path
import plistlib
import subprocess

from pjdios import features, ios, mac_session
from pjdios.common import digest, read
from pjdios.embed import sections

root = Path(__file__).resolve().parents[2]
work = root / 'private/mac/boot-check'
src = root / 'native/apple'
headers = work / 'include'
app = root / 'private/mac/ios/ensemble/derived/Build/Products/Release-iphoneos/DmIOS.app'
obj = mac_session.rewrite('ensemble') / 'modules.o'
fixture = work / 'Fixture.app/Contents'
(fixture / 'MacOS').mkdir(parents=True, exist_ok=True)
(work / 'home').mkdir(exist_ok=True)
info = plistlib.loads((app / 'Info.plist').read_bytes())
assert info['DMLanguage'] == 'zh-Hans'
(fixture / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': 'fixture', 'CFBundleIdentifier': 'local.pjdios.bootcheck', 'DMLanguage': info['DMLanguage']}))
headers.mkdir(exist_ok=True)
manifest = app / 'MOD/manifest.json'
doc = read(manifest)
assert digest(manifest) == ios.expected("ensemble")
(headers / 'PJDBuild.h').write_text(ios.build_header(digest(manifest), doc, len(doc["packs"]), True))
blob = obj.read_bytes()
parts = sections(blob)
(headers / 'PJDObject.h').write_text(mac_session.object_header(blob, parts, mac_session.measured_build()))
assert len(parts) == 15
flags = []
for (seg, sec), data in parts.items():
    path = work / (seg + sec)
    path.write_bytes(data)
    flags += ['-Wl,-sectcreate,' + seg + ',' + sec + ',' + str(path)]
exe = fixture / 'MacOS/fixture'
cmd = ['clang', '-arch', 'arm64', '-Wno-deprecated-declarations', '-I' + str(headers), '-I' + str(root / 'features/song-limit/scores'), '-framework', 'Foundation', str(root / 'tests/binding/apple_boot.m'), str(src / 'PJDA1.m'), str(src / 'PJDIdentity.c'), '-o', str(exe)] + flags
subprocess.run(cmd, check=True)
profile = work / 'sandbox.sb'
profile.write_text('(version 1)\n(allow default)\n(deny network*)\n(deny file-write*)\n(allow file-write* (subpath "' + str(work) + '"))\n')
env = {'PATH': '/usr/bin:/bin', 'HOME': str(work / 'home'), 'CFFIXED_USER_HOME': str(work / 'home'), 'TMPDIR': str(work)}
run = subprocess.run(['/usr/bin/sandbox-exec', '-f', str(profile), str(exe), str(work / 'home'), str(app)], env=env, text=True, capture_output=True)
print(run.stdout, run.stderr, sep='')
assert run.returncode == 0
values = dict(line.split('=', 1) for line in run.stdout.splitlines())
assert features.PRESENTATION.keys() <= set(values["DM_ENV_FILE_KEYS"].split())
assert all(values[key] == str(value) for key, value in features.PRESENTATION.items())
assert values['PJD_OBJECT'] == hashlib.sha256(obj.read_bytes()).hexdigest()
assert values['PJD_MANIFEST'] == hashlib.sha256((app / 'MOD/manifest.json').read_bytes()).hexdigest()
assert values['PJD_MAIN_BUILD'] == 'e2c90615267660a5a9d164454fdc99ca1c348268' + '00' * 12
assert values['DM_LANG'] == 'zh-Hans' and values['DM_NETWORK'] == 'off'
assert values['DM_ROMFS_OVERLAY'] == str(app / 'MOD/romfs')
assert values['DM_AOC_DIR'] == str(app / 'aoc')
assert values['PJD_EXTENSION_DB'] == str(work / 'home/Library/Application Support/JP108-user1-records.sqlite3')
print('all checks passed')
negative = work / 'negative'
negative.mkdir(exist_ok=True)
for name in ('MOD', 'aoc'):
    link = negative / name
    if not link.exists():
        link.symlink_to(app / name, target_is_directory=True)
(negative / 'mods').mkdir(exist_ok=True)
failed = subprocess.run(['/usr/bin/sandbox-exec', '-f', str(profile), str(exe), str(work / 'home'), str(negative)], env=env, text=True, capture_output=True)
assert failed.returncode == 1 and 'boot rejected' in failed.stderr
print('extra mods directory rejected')
