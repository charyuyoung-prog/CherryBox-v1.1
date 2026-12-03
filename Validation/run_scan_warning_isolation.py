#!/usr/bin/env python3
"""Validate multiple-code warnings, renamed sources, and independent same-code works in a disposable simulator."""
from pathlib import Path
import argparse, shutil, subprocess, tempfile, time
ROOT = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--output', type=Path, required=True)
p.add_argument('--workspace', type=Path)
a = p.parse_args(); a.output.mkdir(parents=True, exist_ok=False)
if a.workspace:
    assert a.workspace.parent == Path('/private/tmp') and a.workspace.name.startswith('ScanWarningIsolationQA-')
folder = a.workspace or Path(tempfile.mkdtemp(prefix='ScanWarningIsolationQA-', dir='/private/tmp'))
sim=['xcrun','simctl']; bundle='com.sophie.ScanWarningIsolationQA'; device=None
try:
    for name in ['CherryPlay','CherryPlay.xcodeproj','Configuration']:
        shutil.copytree(ROOT/name,folder/name,dirs_exist_ok=True)
    (folder/'Validation').mkdir(exist_ok=True)
    for name in ['check_render_boundaries.py','RenderBoundaryInputs.xcfilelist']:
        shutil.copy2(ROOT/'Validation'/name,folder/'Validation'/name)
    shutil.copy2(ROOT/'Validation/ScanWarningIsolationQA.swift',folder/'CherryPlay/MyApp.swift')
    device=subprocess.check_output([*sim,'create','ScanWarningIsolationQA','com.apple.CoreSimulator.SimDeviceType.iPhone-17e','com.apple.CoreSimulator.SimRuntime.iOS-27-0'],text=True).strip()
    print('Disposable simulator:',device,flush=True)
    subprocess.run([*sim,'boot',device],check=True)
    with (a.output/'build.log').open('w') as log:
        subprocess.run(['xcodebuild','-jobs','2','-project',str(folder/'CherryPlay.xcodeproj'),'-scheme','CherryPlay','-configuration','Debug',
            '-destination','platform=iOS Simulator,id='+device,'-derivedDataPath',str(folder/'build'),
            '-clonedSourcePackagesDirPath','/private/tmp/CherryPlay-purchase-card-build/SourcePackages','-disableAutomaticPackageResolution',
            'PRODUCT_BUNDLE_IDENTIFIER='+bundle,'CODE_SIGNING_ALLOWED=NO','build'],check=True,stdout=log,stderr=subprocess.STDOUT)
    subprocess.run([*sim,'bootstatus',device,'-b'],check=True)
    subprocess.run([*sim,'install',device,str(folder/'build/Build/Products/Debug-iphonesimulator/CherryPlay.app')],check=True)
    container=Path(subprocess.check_output([*sim,'get_app_container',device,bundle,'data'],text=True).strip())
    for name,flags in [('scan-warnings.txt',[])]:
        subprocess.run([*sim,'launch',device,bundle,*flags],check=True)
        report=container/'Documents'/name; deadline=time.monotonic()+180; text=''
        while time.monotonic()<deadline:
            if report.exists():
                text=report.read_text()
                if 'COMPLETE' in text: break
            time.sleep(0.5)
        (a.output/name).write_text(text)
        print(text,flush=True)
        subprocess.run([*sim,'terminate',device,bundle],check=False)
        assert 'COMPLETE failures=0' in text and 'FAIL ' not in text

finally:
    if device:
        subprocess.run([*sim,'shutdown',device],check=False)
        subprocess.run([*sim,'delete',device],check=False)
    print('Isolated project:',folder,flush=True)
