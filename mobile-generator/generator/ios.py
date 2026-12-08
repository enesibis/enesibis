"""iOS projesi üretimi.

project.pbxproj şablonda placeholder'lı tutulur (PRODUCT_BUNDLE_IDENTIFIER = {{IOS_BUNDLE_ID}}; gibi),
dolayısıyla ortak placeholder adımı onu da doldurur. Burada ikon, Firebase ve plist doğrulaması yapılır.
"""
from __future__ import annotations

import platform
import plistlib
import shutil
import subprocess
from pathlib import Path

from common import TEMPLATES, GeneratorError, render_tree
from icons import ios_icons


def generate(cfg: dict, values: dict, out_root: Path) -> Path:
    dst = out_root / "ios"
    render_tree(TEMPLATES / "ios", dst, values)

    appiconsets = list(dst.rglob("AppIcon.appiconset"))
    if len(appiconsets) != 1:
        raise GeneratorError(f"iOS şablonunda tek bir AppIcon.appiconset bekleniyordu, {len(appiconsets)} bulundu")
    for old in appiconsets[0].glob("*.png"):
        old.unlink()
    ios_icons(cfg["_dir"] / cfg["branding"]["icon"], appiconsets[0], cfg["branding"]["iconBackground"])

    if cfg["features"]["push"]:
        src = cfg["_dir"] / cfg.get("firebase", {}).get("ios", "GoogleService-Info.plist")
        shutil.copy2(src, dst / "App" / "GoogleService-Info.plist")

    # Üretilen her plist geçerli olmalı; ayrıca Info.plist değerleri config ile eşleşmeli.
    for p in dst.rglob("*.plist"):
        try:
            with p.open("rb") as f:
                data = plistlib.load(f)
        except Exception as e:  # noqa: BLE001
            raise GeneratorError(f"Geçersiz plist: {p}: {e}") from e
        if p.name == "Info.plist" and data.get("CFBundleDisplayName") != cfg["shortName"]:
            raise GeneratorError(f"{p}: CFBundleDisplayName config ile uyuşmuyor")
    return dst


def build(project: Path, cfg: dict) -> None:
    if platform.system() != "Darwin":
        raise GeneratorError("iOS build için macOS + Xcode gerekir. Proje üretildi, build'i Mac'te alın.")
    archive = project / "build" / "App.xcarchive"
    subprocess.run(["xcodebuild", "-scheme", "App", "-configuration", "Release", "archive",
                    "-archivePath", str(archive)], cwd=project, check=True)
    subprocess.run(["xcodebuild", "-exportArchive", "-archivePath", str(archive),
                    "-exportOptionsPlist", "ExportOptions.plist", "-exportPath", str(project / "build")],
                   cwd=project, check=True)
