"""Replay the measured Apple session with isolated synthetic score data."""
import os
from pathlib import Path
import subprocess
import tempfile

from pjdios import binding, mac_session
from pjdios.common import ROOT, digest, read, require, validate_mac_nx
from pjdios.songs.catalog import DATABASE

os.chdir(ROOT)
out = ROOT / 'private/mac/binding'
out.mkdir(parents=True, exist_ok=True)
validate_mac_nx()
mod = ROOT / 'private/mac/products/ensemble/MOD'
old = ROOT / 'private/products/ensemble/MOD'
arm = mac_session.rewrite("ensemble")
original, old_page, old_idx, _ = binding.observers()
_, _, _, base, songs = binding.catalog()
files = mac_session.session_sources(mod, ios=True)
gates, page, idx, obj = binding.observer_program(
    arm, (arm / 'main.patched.bin').read_bytes(), mac_session.ensemble_sites())
require((page, idx) == (old_page, old_idx) and gates[:-1] == original and len(gates) == 23,
        'unexpected change to the original 22 observer stubs')
require(mac_session.measured_build().hex() == read(ROOT / 'private/nx/modules.json')['modules']['main']['full'], 'build ID differs')
require(digest(mod / 'romfs' / DATABASE) == digest(old / 'romfs' / DATABASE), 'lyric database differs')
for song in read(mod / 'catalog/songs.json'):
    for ref in song['charts']:
        path = song['resources'][ref]
        require(digest(mod / 'romfs' / path) == digest(old / 'romfs' / path), f'chart differs: {ref}')
fixture = ROOT / 'private/lyric-runtime/product.bin'
info = read(fixture.with_suffix('.json'))
require(info['manifest'] == digest(old / 'manifest.json') and info['sha256'] == digest(fixture), 'old lyric fixture differs')
with tempfile.TemporaryDirectory(dir=out, prefix='run-') as tmp:
    work = Path(tmp)
    (work / 'bound.inc').write_text(binding.binding_text(base, gates, page, idx))
    (work / 'pjd_eden_catalog.h').write_text(files['dm/host/pjd_eden_catalog.h'])
    import unicorn
    lib = Path(unicorn.__file__).parent
    sqlite = ROOT / 'private/scores/sqlite-amalgamation-3550000'
    includes = [f'-I{sqlite}', f'-I{lib / "include"}', '-Ifeatures/song-limit/native', '-Ifeatures/long-lyrics/native', '-Inative/eden', f'-I{work}']
    subprocess.run(['cc', '-std=c11', '-Wall', '-Wextra', '-Werror', '-O1', *includes, '-c', 'tests/binding/test.c', '-o', str(work / 'test.o')], check=True)
    subprocess.run(['cc', '-std=c11', '-Wall', '-Wextra', '-Werror', *includes, 'features/song-limit/native/extension.c', 'features/long-lyrics/native/lyrics.c', 'features/long-lyrics/native/observer.c', 'native/eden/eden.c', str(work / 'test.o'), str(sqlite / 'sqlite3.c'), str(lib / 'lib/libunicorn.2.dylib'), '-lpthread', '-lm', '-o', str(work / 'check')], check=True)
    subprocess.run(['cc', '-std=c11', '-Wall', '-Wextra', '-Werror', '-fsanitize=address,undefined', '-fno-omit-frame-pointer', f'-I{sqlite}', '-Ifeatures/song-limit/native', 'features/song-limit/native/extension.c', 'tests/extension/test.c', str(sqlite / 'sqlite3.c'), '-lpthread', '-o', str(work / 'extension-check')], check=True)
    subprocess.run([str(work / 'extension-check'), str(work / 'extension.db')], check=True)
    env = dict(os.environ, DYLD_LIBRARY_PATH=str(lib / 'lib'))
    identity = [mac_session.measured_build().hex(), digest(mod / 'manifest.json'), obj]
    for mode in ('write', 'read'):
        subprocess.run([str(work / 'check'), str(work / 'synthetic.db'), str(fixture), mode, *identity], env=env, check=True)
print('Apple product binding verified; synthetic database isolated', flush=True)
