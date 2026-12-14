#!/usr/bin/env python3
"""版本号真源：读 `version.json`，写进 / 校验各端工程文件。

为什么要有这一层：Mac / iOS / iPad / Android 手机 / Android TV / Windows 的版本号
分别散在 Info.plist、project.yml、build.gradle.kts、Directory.Build.props 里，
以前各写各的（2.3.0 / 0.2 / 0.1 / 0.1.0）。这里把「产品版本」收敛成一个值，
build 号各端独立递增（iOS / Android 的 build 号必须单调，Mac 的 Build 对外不可见）。

用法：
    python3 Tools/release/version.py check
    python3 Tools/release/version.py bump --version 2.4.0
    python3 Tools/release/version.py bump --version 2.4.0 --build ios=4,androidPhone=2
"""
import argparse
import datetime
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VERSION_FILE = ROOT / 'version.json'
INFO_PLIST = ROOT / 'Resources/Info.plist'
PROJECT_YML = ROOT / 'Apps/project.yml'
ANDROID_MOBILE = ROOT / 'Luma.Android/mobile/build.gradle.kts'
ANDROID_TV = ROOT / 'Luma.Android/tv/build.gradle.kts'
WINDOWS_PROPS = ROOT / 'Luma.Windows/Directory.Build.props'
README = ROOT / 'README.md'
CHANGELOG = ROOT / 'CHANGELOG.md'

SEMVER = re.compile(r'^\d+\.\d+\.\d+$')


def load_source():
    return json.loads(VERSION_FILE.read_text(encoding='utf-8'))


def read_text(path):
    return path.read_text(encoding='utf-8')


def write_text(path, text):
    path.write_text(text, encoding='utf-8')


def plist_values(text):
    version = re.search(r'<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>', text)
    build = re.search(r'<key>CFBundleVersion</key>\s*<string>([^<]+)</string>', text)
    return (version.group(1) if version else None), (build.group(1) if build else None)


def project_values(text):
    """iOS / iPad 与两个 Widget 扩展共四处；版本必须一致，build 取最大值（Widget 可能落后一拍）。"""
    versions = re.findall(r'CFBundleShortVersionString:\s*"([^"]+)"', text)
    builds = [int(value) for value in re.findall(r'CFBundleVersion:\s*"([^"]+)"', text)]
    return (sorted(set(versions)), max(builds) if builds else None)


def gradle_values(text):
    version = re.search(r'versionName\s*=\s*"([^"]+)"', text)
    code = re.search(r'versionCode\s*=\s*(\d+)', text)
    return (version.group(1) if version else None), int(code.group(1)) if code else None


def windows_values(text):
    version = re.search(r'<Version>([^<]+)</Version>', text)
    return version.group(1) if version else None


def actual_state():
    plist_version, plist_build = plist_values(read_text(INFO_PLIST))
    ios_versions, ios_build = project_values(read_text(PROJECT_YML))
    mobile_version, mobile_code = gradle_values(read_text(ANDROID_MOBILE))
    tv_version, tv_code = gradle_values(read_text(ANDROID_TV))
    return {
        'macos': (plist_version, plist_build),
        'ios': ('/'.join(ios_versions), ios_build),
        'androidPhone': (mobile_version, mobile_code),
        'androidTV': (tv_version, tv_code),
        'windows': (windows_values(read_text(WINDOWS_PROPS)), None),
    }


def readme_version():
    text = read_text(README)
    match = re.search(r'Luma-(\d+\.\d+\.\d+)-macOS\.zip', text)
    return match.group(1) if match else None


def changelog_versions():
    return set(re.findall(r'^## (\d+\.\d+\.\d+)', read_text(CHANGELOG), re.MULTILINE))


def command_check():
    source = load_source()
    marketing = source['marketing']
    builds = source['builds']
    actual = actual_state()
    problems = []

    def compare(label, got, want):
        mark = 'OK' if str(got) == str(want) else '不一致'
        print(f'{label:<16} {str(got):<16} 期望 {want:<16} {mark}')
        if mark != 'OK':
            problems.append(f'{label}: {got} != {want}')

    print(f'version.json 产品版本 {marketing}\n')
    compare('macOS 版本', actual['macos'][0], marketing)
    compare('macOS build', actual['macos'][1], builds['macos'])
    compare('iOS 版本', actual['ios'][0], marketing)
    compare('iOS build', actual['ios'][1], builds['ios'])
    compare('Android 手机版本', actual['androidPhone'][0], marketing)
    compare('Android 手机 code', actual['androidPhone'][1], builds['androidPhone'])
    compare('Android TV 版本', actual['androidTV'][0], marketing)
    compare('Android TV code', actual['androidTV'][1], builds['androidTV'])
    compare('Windows 版本', actual['windows'][0], marketing)
    compare('README 下载版本', readme_version(), marketing)

    if marketing not in changelog_versions():
        problems.append(f'CHANGELOG 缺 `## {marketing}` 小节')
        print(f'{"CHANGELOG":<16} 缺 {marketing} 小节（发版前补）')

    if problems:
        print('\n版本号不一致：先跑 make bump VERSION=%s' % marketing)
        return 1
    print('\n版本号一致')
    return 0


def replace_once(pattern, replacement, text, label):
    new, count = re.subn(pattern, replacement, text, count=1)
    if count != 1:
        raise SystemExit(f'没找到 {label}，请手动检查')
    return new


def command_bump(args):
    version = args.version
    if not SEMVER.match(version):
        raise SystemExit('版本号要写成 x.y.z')
    source = load_source()
    builds = dict(source['builds'])
    if args.build:
        for pair in args.build.split(','):
            key, _, value = pair.partition('=')
            if key not in builds or not value.isdigit():
                raise SystemExit(f'--build 写法：ios=4,androidPhone=2，收到 {pair}')
            builds[key] = int(value)
    else:
        # 默认每端 build 号 +1：发版时 build 必须单调递增。
        for key in builds:
            builds[key] += 1

    changed = []

    # macOS：Info.plist 是 Bundle 版本的真源，打包脚本从这里读。
    text = read_text(INFO_PLIST)
    text = replace_once(r'(<key>CFBundleShortVersionString</key>\s*<string>)[^<]+(</string>)',
                        rf'\g<1>{version}\g<2>', text, 'Info.plist 版本')
    text = replace_once(r'(<key>CFBundleVersion</key>\s*<string>)[^<]+(</string>)',
                        rf'\g<1>{builds["macos"]}\g<2>', text, 'Info.plist Build')
    write_text(INFO_PLIST, text)
    changed.append(f'Resources/Info.plist → {version} ({builds["macos"]})')

    # iOS / iPad / 两个 Widget：四处版本一起改，build 统一成 App 的 build。
    text = read_text(PROJECT_YML)
    text = re.sub(r'CFBundleShortVersionString:\s*"[^"]+"',
                  f'CFBundleShortVersionString: "{version}"', text)
    text = re.sub(r'CFBundleVersion:\s*"[^"]+"',
                  f'CFBundleVersion: "{builds["ios"]}"', text)
    write_text(PROJECT_YML, text)
    changed.append(f'Apps/project.yml → {version} ({builds["ios"]})')

    for path, key, label in ((ANDROID_MOBILE, 'androidPhone', 'Android 手机'),
                             (ANDROID_TV, 'androidTV', 'Android TV')):
        text = read_text(path)
        text = re.sub(r'versionName\s*=\s*"[^"]+"', f'versionName = "{version}"', text)
        text = re.sub(r'versionCode\s*=\s*\d+', f'versionCode = {builds[key]}', text)
        write_text(path, text)
        changed.append(f'{path.relative_to(ROOT)} → {version} ({builds[key]})')

    text = read_text(WINDOWS_PROPS)
    text = replace_once(r'<Version>[^<]+</Version>', f'<Version>{version}</Version>',
                        text, 'Windows <Version>')
    write_text(WINDOWS_PROPS, text)
    changed.append(f'Luma.Windows/Directory.Build.props → {version}')

    # README 下载区：版本与 GitHub Releases 路径（macOS / iPhone / iPad / Android / Windows 一起改）。
    text = read_text(README)
    text = re.sub(r'v\d+\.\d+\.\d+/Luma-\d+\.\d+\.\d+-',
                  f'v{version}/Luma-{version}-', text)
    text = re.sub(r'\[Luma \d+\.\d+\.\d+\]', f'[Luma {version}]', text)
    write_text(README, text)
    changed.append(f'README.md → {version}')

    source['marketing'] = version
    source['builds'] = builds
    source['updatedAt'] = datetime.date.today().isoformat()
    VERSION_FILE.write_text(json.dumps(source, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    changed.append(f'version.json → {version} {builds}')

    for line in changed:
        print('写入', line)
    if version not in changelog_versions():
        print(f'\n提醒：CHANGELOG.md 还没有 `## {version}` 小节，发版前补上。')
    return 0


def main():
    parser = argparse.ArgumentParser(description='拾光多端版本号真源')
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('check', help='逐端比对版本号，不一致退出 1')
    bump = sub.add_parser('bump', help='写入新版本号并同步各端')
    bump.add_argument('--version', required=True, help='产品版本，x.y.z')
    bump.add_argument('--build', help='只改指定 build，例如 ios=4,androidPhone=2；默认全部 +1')
    args = parser.parse_args()
    return command_check() if args.command == 'check' else command_bump(args)


if __name__ == '__main__':
    sys.exit(main())