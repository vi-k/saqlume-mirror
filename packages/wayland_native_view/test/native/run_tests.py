"""Saqlume's native cases of the fork, built against the window's own Linux build.

Upstream's runner built its example app; the fork has no example, so this takes the plugin's
objects from the Saqlume window's build: `flutter build linux --debug` in the repository's root
first (scripts/check-linux-window.sh does). Fails, rather than skipping, when that build is not
there.
"""
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

package = Path(__file__).resolve().parents[2]
app = package.parents[1]
builds = list((app / 'build/linux').glob('*/debug/plugins/wayland_native_view'))
if len(builds) != 1:
    sys.exit(f'run_tests.py: expected one debug build of the window, found {builds}: '
             'run `flutter build linux --debug` in the repository root first')
build = builds[0]
objects = [str(o) for o in (build / 'CMakeFiles/wayland_native_view_plugin.dir').rglob('*.o')
           if o.name != 'wayland_native_view_plugin.cc.o']
flutter = app / 'linux/flutter/ephemeral'
flags = shlex.split(subprocess.check_output([
    'pkg-config', '--cflags', '--libs', 'gtk+-3.0', 'wayland-server',
    'wayland-client', 'xkbcommon', 'pixman-1', 'egl', 'epoxy',
], text=True))
common = [
    os.environ.get('CXX', 'c++'), '-std=c++17', '-g',
    f'-I{package / "linux"}', f'-I{build / "protocols"}', f'-I{flutter}',
]
with tempfile.TemporaryDirectory(prefix='wnv-native-tests-') as temporary:
    os.chmod(temporary, 0o700)
    test_env = dict(os.environ, XDG_RUNTIME_DIR=temporary)
    for name in ['layout_test']:
        binary = Path(temporary) / name
        subprocess.run(common + [str(Path(__file__).with_name(name + '.cc'))] + objects + flags
                       + [f'-L{flutter}', f'-Wl,-rpath,{flutter}', '-lflutter_linux_gtk',
                          '-lpthread', '-o', str(binary)], check=True)
        subprocess.run([str(binary)], check=True, env=test_env)
