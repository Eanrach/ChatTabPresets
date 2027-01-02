#!/usr/bin/env python3
"""Build the distributable ChatTabPresets zip and SHA-256 checksum.

Usage:
    python tools/build_release.py
    python tools/build_release.py --out dist

The archive contains a single top-level ChatTabPresets/ addon folder that can
be extracted directly into World of Warcraft/_retail_/Interface/AddOns/.
Only addon files and user-facing documentation are included; tests and
research notes stay in the project repository.
"""

from __future__ import annotations

import argparse
import hashlib
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ADDON_NAME = "ChatTabPresets"
ADDON_DIR = ROOT / "addon" / ADDON_NAME
EXPECTED_INTERFACE = "120107"

# Local checkout prefixes that must not be shipped in the public README inside
# the release archive. The repository copy keeps the user's working paths.
README_LOCAL_PREFIXES = (
    "D:\\DSH_workspaces\\魔兽世界\\ChatTabPresets",
    "D:/DSH_workspaces/魔兽世界/ChatTabPresets",
)


def read_toc_meta(toc_path: Path) -> dict[str, str]:
    meta: dict[str, str] = {}
    for line in toc_path.read_text(encoding="utf-8-sig").splitlines():
        m = re.match(r"^\s*##\s*([^:]+?)\s*:\s*(.*?)\s*$", line)
        if m:
            meta[m.group(1)] = m.group(2)
    return meta


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build ChatTabPresets release zip")
    parser.add_argument("--out", default=str(ROOT / "dist"), help="output directory")
    args = parser.parse_args(argv)

    toc = ADDON_DIR / f"{ADDON_NAME}.toc"
    if not toc.is_file():
        print(f"ERROR: TOC not found: {toc}", file=sys.stderr)
        return 2
    meta = read_toc_meta(toc)
    version = meta.get("Version", "0.0.0")
    interface = meta.get("Interface", "")
    if interface != EXPECTED_INTERFACE:
        print(f"ERROR: TOC Interface is {interface!r}, expected {EXPECTED_INTERFACE!r}", file=sys.stderr)
        return 2

    # The addon code files listed in the TOC (order preserved) must exist.
    listed = []
    for line in toc.read_text(encoding="utf-8-sig").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        listed.append(line)
    for rel in listed:
        path = ADDON_DIR / rel.replace("\\", "/")
        if not path.is_file():
            print(f"ERROR: TOC lists a missing file: {rel}", file=sys.stderr)
            return 2

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    zip_path = out_dir / f"{ADDON_NAME}-v{version}.zip"
    if zip_path.exists():
        zip_path.unlink()

    docs = {
        "README.md": ROOT / "README.md",
        "CHANGELOG.md": ROOT / "CHANGELOG.md",
        "LICENSE": ROOT / "LICENSE",
    }
    files = sorted(ADDON_DIR.rglob("*"))
    entries: list[tuple[Path, str]] = []
    for path in files:
        if path.is_file() and "__pycache__" not in path.parts:
            entries.append((path, f"{ADDON_NAME}/{path.relative_to(ADDON_DIR).as_posix()}"))
    for name, path in docs.items():
        if path.is_file():
            entries.append((path, f"{ADDON_NAME}/{name}"))

    seen = set()
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for path, arcname in entries:
            if arcname in seen:
                continue
            seen.add(arcname)
            if path.name == "README.md":
                text = path.read_text(encoding="utf-8")
                for prefix in README_LOCAL_PREFIXES:
                    text = text.replace(prefix, "<仓库目录>")
                zf.writestr(arcname, text.encode("utf-8"))
            else:
                zf.write(path, arcname)
        # Explicit directory entry so empty/odd unzip tools retain the folder.
        zf.writestr(zipfile.ZipInfo(f"{ADDON_NAME}/"), b"")

    digest = hashlib.sha256(zip_path.read_bytes()).hexdigest()
    sums = out_dir / "SHA256SUMS.txt"
    sums.write_text(f"{digest}  {zip_path.name}\n", encoding="utf-8")
    print(f"Built: {zip_path}")
    print(f"Version: {version} | Interface: {interface} | Files: {len(seen)}")
    print(f"SHA-256: {digest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
