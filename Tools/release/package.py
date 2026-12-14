#!/usr/bin/env python3
"""发布归档：把各端产物收进 `dist/<版本>/`，统一命名 + 校验和 + release.json。

约定（与 `docs/release/release-runbook.md` 一致）：
    dist/<版本>/Luma-<版本>-macOS.zip
    dist/<版本>/Luma-<版本>-iPhone-unsigned.ipa
    dist/<版本>/Luma-<版本>-iPad-unsigned.ipa
    dist/<版本>/Luma-<版本>-android-phone.apk
    dist/<版本>/Luma-<版本>-android-tv.apk
    dist/<版本>/Luma-<版本>-windows-arm64.zip
    dist/<版本>/SHA256SUMS
    dist/<版本>/release.json        # 更新检查与发布台账都读它

用法：
    python3 Tools/release/package.py --version 2.3.0
    python3 Tools/release/package.py --version 2.3.0 --windows /path/Luma-2.3.0-windows-arm64.zip
    python3 Tools/release/package.py --version 2.3.0 --allow-missing   # 只收已有的端
"""
import argparse
import datetime
import hashlib
import json
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VERSION_FILE = ROOT / 'version.json'

# 平台 -> (源文件候选, 目标文件名后缀, 安装说明, 签名状态)
ARTIFACTS = [
    ('macos',
     [ROOT / 'build/Luma-{v}-macOS.zip'],
     'macOS.zip',
     '解压后拖进「应用程序」；本地自签，首次打开需右键「打开」',
     'local-self-signed'),
    ('ios-phone',
     [ROOT / 'build/Luma-{v}-iPhone-unsigned.ipa'],
     'iPhone-unsigned.ipa',
     'Sideloadly / AltStore 用本机 Apple ID 重签，7 天有效；正式内测走 TestFlight',
     'unsigned'),
    ('ios-pad',
     [ROOT / 'build/Luma-{v}-iPad-unsigned.ipa'],
     'iPad-unsigned.ipa',
     '同 iPhone：侧载重签，或走 TestFlight',
     'unsigned'),
    ('android-phone',
     [ROOT / 'Luma.Android/mobile/build/outputs/apk/release/mobile-release.apk',
      ROOT / 'Luma.Android/mobile/build/outputs/apk/debug/mobile-debug.apk'],
     'android-phone.apk',
     '允许「安装未知来源应用」后直接安装；versionCode 单调递增',
     'debug-keystore（仅侧载）'),
    ('android-tv',
     [ROOT / 'Luma.Android/tv/build/outputs/apk/release/tv-release.apk',
      ROOT / 'Luma.Android/tv/build/outputs/apk/debug/tv-debug.apk'],
     'android-tv.apk',
     '用 U 盘或 `adb install -r` 装到电视 / 盒子',
     'debug-keystore（仅侧载）'),
    ('windows',
     [ROOT / 'build/Luma-{v}-windows-arm64.zip'],
     'windows-arm64.zip',
     '解压后 Luma.Windows.Checks.exe serve <图库目录>；主机命令行，暂无图形客户端',
     'unsigned'),
]


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def pick(candidates, version):
    for pattern in candidates:
        path = Path(str(pattern).format(v=version))
        if path.exists():
            return path
    return None


def main():
    parser = argparse.ArgumentParser(description='拾光发布归档')
    parser.add_argument('--version', help='产品版本，默认读 version.json')
    parser.add_argument('--windows', help='Windows 产物路径（VM 里构建后拷回来）')
    parser.add_argument('--allow-missing', action='store_true', help='缺端时不报错，只收已有的')
    args = parser.parse_args()

    source = json.loads(VERSION_FILE.read_text(encoding='utf-8'))
    version = args.version or source['marketing']
    out_dir = ROOT / 'dist' / version
    # 每次重新归档都从这个版本目录清空开始：上一次多出来的产物不能留在台账里。
    if out_dir.is_dir():
        for stale in out_dir.iterdir():
            if stale.is_file():
                stale.unlink()
    out_dir.mkdir(parents=True, exist_ok=True)

    entries = [list(item) for item in ARTIFACTS]
    if args.windows:
        for item in entries:
            if item[0] == 'windows':
                item[1] = [Path(args.windows).expanduser()]

    copied, missing = [], []
    for platform, candidates, suffix, install, signing in entries:
        found = pick(candidates, version)
        if found is None:
            missing.append((platform, suffix))
            continue
        target = out_dir / f'Luma-{version}-{suffix}'
        if found.resolve() != target.resolve():
            shutil.copy2(found, target)
        copied.append({
            'platform': platform,
            'filename': target.name,
            'bytes': target.stat().st_size,
            'sha256': sha256(target),
            'install': install,
            'signing': signing,
        })
        print(f'收集 {platform:<14} {target.relative_to(ROOT)}')

    for platform, suffix in missing:
        print(f'缺少 {platform:<14} Luma-{version}-{suffix}')

    if missing and not args.allow_missing:
        print('\n产物不全。按 docs/release/release-runbook.md 的「构建」一节补齐，'
              '或加 --allow-missing 只发已有的端。')
        return 1

    sums = out_dir / 'SHA256SUMS'
    sums.write_text(''.join(f'{item["sha256"]}  {item["filename"]}\n' for item in copied),
                    encoding='utf-8')
    manifest = {
        'product': 'Luma',
        'version': version,
        'builds': source.get('builds', {}),
        'channel': 'github-releases',
        'generatedAt': datetime.datetime.now().astimezone().isoformat(timespec='seconds'),
        'artifacts': copied,
    }
    manifest_path = out_dir / 'release.json'
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n',
                             encoding='utf-8')
    print(f'\n归档完成：{out_dir.relative_to(ROOT)}（{len(copied)} 个产物，'
          f'SHA256SUMS + release.json）')
    return 0


if __name__ == '__main__':
    sys.exit(main())