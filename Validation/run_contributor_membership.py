#!/usr/bin/env python3
"""Check contributor membership saving and capture the actual header/editor in a disposable simulator."""
from pathlib import Path
import argparse, shutil, subprocess, time
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--workspace', type=Path, required=True)
p.add_argument('--output', type=Path, required=True)
a = p.parse_args()
assert a.workspace.parent == Path('/private/tmp') and a.workspace.name.startswith('ScanWarningIsolationQA-')
a.output.mkdir(parents=True, exist_ok=False)
root = Path(__file__).resolve().parents[1]
for name in ['CherryPlay', 'CherryPlay.xcodeproj', 'Configuration']:
    shutil.copytree(root/name, a.workspace/name, dirs_exist_ok=True)
shutil.copy2(root/'Validation/ContributorMembershipQA.swift', a.workspace/'CherryPlay/MyApp.swift')
sim = ['xcrun', 'simctl']; bundle = 'com.sophie.ScanWarningIsolationQA'
device = subprocess.check_output([*sim, 'create', 'ContributorMembershipQA', 'com.apple.CoreSimulator.SimDeviceType.iPhone-17e', 'com.apple.CoreSimulator.SimRuntime.iOS-27-0'], text=True).strip()
try:
    subprocess.run([*sim, 'boot', device], check=True)
    with (a.output/'build.log').open('w') as log:
        subprocess.run(['xcodebuild', '-jobs', '2', '-project', str(a.workspace/'CherryPlay.xcodeproj'), '-scheme', 'CherryPlay', '-configuration', 'Debug', '-destination', 'platform=iOS Simulator,id='+device, '-derivedDataPath', str(a.workspace/'build'), '-clonedSourcePackagesDirPath', '/private/tmp/CherryPlay-purchase-card-build/SourcePackages', '-disableAutomaticPackageResolution', 'PRODUCT_BUNDLE_IDENTIFIER='+bundle, 'CODE_SIGNING_ALLOWED=NO', 'build'], stdout=log, stderr=subprocess.STDOUT, check=True)
    subprocess.run([*sim, 'bootstatus', device, '-b'], check=True)
    subprocess.run([*sim, 'install', device, str(a.workspace/'build/Build/Products/Debug-iphonesimulator/CherryPlay.app')], check=True)
    subprocess.run([*sim, 'launch', device, bundle], check=True)
    data = Path(subprocess.check_output([*sim, 'get_app_container', device, bundle, 'data'], text=True).strip())
    report = data/'Documents/membership.txt'; deadline = time.monotonic()+90
    while time.monotonic() < deadline:
        result = report.read_text() if report.exists() else ''
        if 'COMPLETE' in result: break
        time.sleep(.5)
    (a.output/'results.txt').write_text(result)
    print(result, flush=True)
    assert 'COMPLETE failures=0' in result
    time.sleep(2)
    subprocess.run([*sim, 'io', device, 'screenshot', str(a.output/'header.png')], check=True)
    subprocess.run([*sim, 'terminate', device, bundle], check=True)
    subprocess.run([*sim, 'launch', device, bundle, '-Batch'], check=True)
    # 第二次冷启动在模拟器中可能仍停在启动帧，等待页面完成显示再取图。
    time.sleep(18)
    subprocess.run([*sim, 'io', device, 'screenshot', str(a.output/'membership.png')], check=True)
    for name in ['header', 'membership']:
        subprocess.run(['sips', '-s', 'format', 'jpeg', '-Z', '1280', str(a.output/(name+'.png')), '--out', str(a.output/(name+'.jpg'))], check=True, stdout=subprocess.DEVNULL)
finally:
    subprocess.run([*sim, 'shutdown', device]); subprocess.run([*sim, 'delete', device])
