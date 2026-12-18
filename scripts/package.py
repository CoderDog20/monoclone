#!/usr/bin/env python3
"""Build a signed archive. Versioned releases in ~/Applications also update the stable launcher."""
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import sys
import re
import os
import fcntl
from uuid import uuid4

root = Path(__file__).resolve().parents[1]
applications = Path.home() / "Applications"
current = applications / "MonoClone.app"
version_pattern = re.compile(r"MonoClone-(\d+(?:\.\d+){1,2})\.app")

def version_parts(value):
    parts = tuple(map(int, value.split(".")))
    return parts + (0,) * (3 - len(parts))

def installed_version():
    if not current.exists():
        return "0.0"
    with (current / "Contents/Info.plist").open("rb") as info_file:
        return plistlib.load(info_file)["CFBundleShortVersionString"]

version = (root / "VERSION").read_text().strip()

def next_release():
    # The release name comes from the single VERSION file at the repo root.
    return applications / f"MonoClone-{version}.app"

destination = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else current
if destination.parent.resolve() == applications.resolve():
    applications.mkdir(exist_ok=True)
    lock = (applications / ".monoclone-package.lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX)
    if destination.name == current.name:
        destination = next_release()
version_match = version_pattern.fullmatch(destination.name)
build_number = str(int(version.replace('.', '')))
subprocess.run(['swift', 'build', '-c', 'release', '--package-path', str(root)], check=True)
bin_dir = Path(subprocess.check_output(['swift', 'build', '-c', 'release', '--package-path', str(root), '--show-bin-path'], text=True).strip())
with tempfile.TemporaryDirectory(prefix='monoclone-package-') as staging:
    staging = Path(staging)
    app = staging / 'MonoClone.app'
    mac = app / 'Contents' / 'MacOS'
    resources = app / 'Contents' / 'Resources'
    mac.mkdir(parents=True)
    resources.mkdir()
    shutil.copy2(bin_dir / 'MonoClone', mac / 'MonoClone')
    png = staging / 'icon.png'
    shutil.copy2(root / 'scripts/icon-mac-1024.png', png)  # new M icon, rendered from scripts/icon-src/icon-mac.svg
    iconset = staging / 'AppIcon.iconset'
    iconset.mkdir()
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f'icon_{size}x{size}' + ('@2x' if scale == 2 else '') + '.png'
            subprocess.run(['sips', '-z', str(size*scale), str(size*scale), str(png), '--out', str(iconset / name)], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(['iconutil', '-c', 'icns', str(iconset), '-o', str(resources / 'AppIcon.icns')], check=True)
    info = dict(CFBundleExecutable='MonoClone', CFBundleIdentifier='app.monoclone.MonoClone', CFBundleName='MonoClone', CFBundleDisplayName='MonoClone', CFBundlePackageType='APPL', CFBundleShortVersionString=version, CFBundleVersion=build_number, CFBundleIconFile='AppIcon', LSMinimumSystemVersion='15.0', NSHighResolutionCapable=True, NSPrincipalClass='NSApplication', NSAppTransportSecurity={'NSAllowsArbitraryLoads': True})
    with (app / 'Contents/Info.plist').open('wb') as f:
        plistlib.dump(info, f)
    # Sign with the local Apple Development certificate so every build has the same identity
    # and Keychain "Always Allow" carries over. Ad-hoc ('-') changes identity on each build.
    found = subprocess.check_output(['security', 'find-identity', '-v', '-p', 'codesigning'], text=True)
    identity = next((line.split()[1] for line in found.splitlines() if '"Apple Development' in line), '-')
    if identity == '-':
        print('Warning: no Apple Development certificate; Keychain will ask for the password again.')
    subprocess.run(['codesign', '--force', '--deep', '--sign', identity, str(app)], check=True)
    if destination.exists():
        raise SystemExit(f'Refusing to replace an existing app: {destination}. Choose a new output path.')
    destination.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['ditto', str(app), str(destination)], check=True)
    subprocess.run(['codesign', '--verify', '--deep', '--strict', str(destination)], check=True)
    print(f'Built {destination}. The app was not opened.')

    if version_match and destination.parent.resolve() == applications.resolve():
        current_version = installed_version()
        if version_parts(version) >= version_parts(current_version):
            backups = applications / "MonoClone Backups"
            backups.mkdir(exist_ok=True)
            saved = backups / f"MonoClone-{current_version}-{uuid4().hex[:8]}.app"
            with tempfile.TemporaryDirectory(prefix=".monoclone-install-", dir=applications) as install_dir:
                staged = Path(install_dir) / "MonoClone.app"
                subprocess.run(["ditto", str(app), str(staged)], check=True)
                subprocess.run(["codesign", "--verify", "--deep", "--strict", str(staged)], check=True)
                if current.exists():
                    os.rename(current, saved)
                try:
                    os.rename(staged, current)
                except OSError:
                    if saved.exists():
                        os.rename(saved, current)
                    raise
            print(f"Updated stable launcher at {current}.")
