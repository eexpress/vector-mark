#!/usr/bin/env python3
"""校验 tag 与项目/打包/CHANGELOG 版本一致，并提取 GitHub Release 说明片段。"""

import argparse
from datetime import date
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]


def fail(message: str) -> "NoReturn":
    print(f"release check failed: {message}", file=sys.stderr)
    sys.exit(1)


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", required=True, help="例如 v0.3.1")
    parser.add_argument("--output", required=True, help="输出的 Markdown 片段路径")
    parser.add_argument("--check-tag-object", action="store_true", help="要求远端/本地 tag 为附注标签")
    args = parser.parse_args()

    match = re.fullmatch(r"v(\d+\.\d+\.\d+)", args.tag)
    if not match:
        fail(f"tag {args.tag!r} 不是 vX.Y.Z 格式")
    version = match.group(1)

    if args.check_tag_object:
        result = subprocess.run(
            ["git", "-C", str(ROOT), "cat-file", "-t", f"refs/tags/{args.tag}"],
            text=True,
            capture_output=True,
            check=False,
        )
        kind = result.stdout.strip()
        if result.returncode != 0 or kind != "tag":
            fail(f"{args.tag} 必须是注解标签（git tag -a），当前类型为 {kind or '缺失'}")

    meson = re.search(r"\bversion:\s*'([^']+)'", read("meson.build"))
    spec_version = re.search(r"^Version:\s*(\S+)\s*$", read("vector-mark.spec"), re.M)
    spec_release = re.search(r"^Release:\s*([^\s{%]+)", read("vector-mark.spec"), re.M)
    deb_changelog = re.search(r"^vector-mark\s*\(([^)]+)\)", read("debian/changelog"), re.M)

    if not meson or meson.group(1) != version:
        fail(f"meson.build version 与 tag 不一致（tag={version}, meson={meson.group(1) if meson else None}）")
    if not spec_version or spec_version.group(1) != version:
        fail(f"vector-mark.spec Version 与 tag 不一致")
    if not spec_release or spec_release.group(1) != "1":
        fail(f"新 tag 发布要求 spec Release 为 1，当前为 {spec_release.group(1) if spec_release else None}")
    if not deb_changelog or deb_changelog.group(1) != f"{version}-1":
        fail(f"debian/changelog 首行版本应为 {version}-1，当前为 {deb_changelog.group(1) if deb_changelog else None}")

    metainfo = read("vector-mark.metainfo.xml")
    if f'<release version="{version}"' not in metainfo:
        fail(f"vector-mark.metainfo.xml 缺少 {version} release 条目")

    changelog = read("CHANGELOG.md")
    heading = re.search(rf"^## \[{re.escape(version)}\] - (\d{{4}}-\d{{2}}-\d{{2}})\s*$", changelog, re.M)
    if not heading:
        fail(f"CHANGELOG.md 缺少 '## [{version}] - YYYY-MM-DD' 小节")
    try:
        date.fromisoformat(heading.group(1))
    except ValueError as exc:
        fail(f"CHANGELOG 日期无效：{exc}")

    start = heading.end()
    next_section = re.search(r"^## ", changelog[start:], re.M)
    end = start + next_section.start() if next_section else len(changelog)
    body = changelog[start:end].strip()
    if not body:
        fail(f"CHANGELOG 的 {version} 小节为空")

    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(body + "\n", encoding="utf-8")
    print(f"release metadata OK: {args.tag} -> {version}; notes: {len(body)} chars")
    return 0


if __name__ == "__main__":
    sys.exit(main())
