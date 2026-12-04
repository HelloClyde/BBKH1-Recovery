#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Package only explicit public files, after matching PowerShell test reports."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import zipfile

HERE = Path(__file__).resolve().parent
RUNTIME = (
    'compatibility-core.ps1', 'h1-usb-compat.ps1',
    '开启USB磁盘兼容.cmd', '恢复原设置.cmd', '查看当前状态.cmd',
    'README.md', 'SOURCE.md', 'RELEASE.md', 'VERSION', 'tests.ps1', 'package.py',
)
TESTED = ('compatibility-core.ps1', 'h1-usb-compat.ps1', 'tests.ps1')


def digest(data):
    return hashlib.sha256(data).hexdigest()


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, indent=2) + '\n').encode('utf-8')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--report', action='append', type=Path, required=True)
    parser.add_argument('--output', type=Path, default=Path('dist/usb-storage'))
    args = parser.parse_args()
    version = (HERE / 'VERSION').read_text(encoding='utf-8').strip()
    require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version), 'Invalid VERSION')
    files = {name: (HERE / name).read_bytes() for name in RUNTIME}
    # Git's Windows checkout must not silently drop the PS 5.1 encoding requirement.
    for name in TESTED:
        require(files[name].startswith(b'\xef\xbb\xbf'), f'{name}: UTF-8 BOM is required')
    for name in RUNTIME:
        if name.endswith('.cmd'):
            files[name].decode('ascii')
            require(b'\r\n' in files[name] and b'\n' not in files[name].replace(b'\r\n', b''),
                    f'{name}: CMD requires CRLF')
    hashes = {name: digest(files[name]) for name in TESTED}
    reports = []
    majors = set()
    for path in args.report:
        report = json.loads(path.read_text(encoding='utf-8-sig'))
        require(report.get('Passed') is True and len(report.get('Cases', [])) >= 33,
                f'{path}: missing successful checks')
        require(report.get('Backend') == 'in-memory only'
                and report.get('HklmChanged') is False
                and report.get('DeviceAccessed') is False
                and report.get('ActualUacTested') is False, f'{path}: unexpected test scope')
        require(report.get('SourceSha256') == hashes, f'{path}: test report source mismatch')
        majors.add(report['PowerShell'].split('.')[0])
        reports.append(report)
    require({'5', '7'} <= majors, 'Both Windows PowerShell 5.1 and PowerShell 7 reports are required')
    license_path = HERE / 'LICENSE'
    if not license_path.exists():
        license_path = HERE.parents[1] / 'LICENSE'
    files['LICENSE'] = license_path.read_bytes()
    files['使用说明.txt'] = b'\xef\xbb\xbf' + files['README.md'].decode('utf-8-sig').replace('\r\n', '\n').replace('\n', '\r\n').encode('utf-8')
    verification = {
        'Tool': 'H1 USB storage compatibility', 'Version': version,
        'SourceCommit': os.environ.get('GITHUB_SHA', 'local-uncommitted'),
        'Tests': reports,
        'Scope': 'In-memory tests only. UAC and physical device behavior are not tested.',
        'SourceSha256': {name: digest(data) for name, data in files.items()},
    }
    files['validation.json'] = json_bytes(verification)
    files['SHA256.json'] = json_bytes({name: digest(data) for name, data in files.items()})
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    archive = output / f'H1-USB-storage-compat-v{version}.zip'
    with zipfile.ZipFile(archive, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for name, data in sorted(files.items()):
            info = zipfile.ZipInfo(name, date_time=(2026, 12, 4, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o100644 << 16
            zf.writestr(info, data)
    # Read the actual ZIP back before it is eligible for release.
    with zipfile.ZipFile(archive) as zf:
        require(zf.testzip() is None, 'ZIP CRC failure')
        require(set(zf.namelist()) == set(files), 'ZIP file whitelist mismatch')
        for name, data in files.items():
            require(zf.read(name) == data, f'ZIP content mismatch: {name}')
    proof = output / 'verification.json'
    proof.write_bytes(json_bytes(verification))
    (output / 'SHA256SUMS.txt').write_text(
        ''.join(f'{digest(path.read_bytes())}  {path.name}\n' for path in (archive, proof)),
        encoding='ascii', newline='\n')
    print(f'Package verified: {archive.name} ({archive.stat().st_size} bytes)')
    print(f'SHA256: {digest(archive.read_bytes())}')


if __name__ == '__main__':
    main()
