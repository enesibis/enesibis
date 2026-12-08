"""Android projesi üretimi."""
from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

from common import TEMPLATES, GeneratorError, render_tree
from icons import android_icons


def generate(cfg: dict, values: dict, out_root: Path) -> Path:
    dst = out_root / "android"
    pkg_dir = cfg["android"]["packageName"].replace(".", "/")

    # __PACKAGE_DIR__ klasörü gerçek paket yoluna taşınır (com/b2bstore/firma/)
    def path_map(rel: Path) -> Path:
        return Path(str(rel).replace("__PACKAGE_DIR__", pkg_dir))

    render_tree(TEMPLATES / "android", dst, values, path_map)

    android_icons(
        cfg["_dir"] / cfg["branding"]["icon"],
        dst / "app/src/main/res",
        out_root / "store",
        cfg["branding"]["iconBackground"],
    )

    splash = cfg["branding"].get("splash")
    if splash:
        d = dst / "app/src/main/res/drawable-nodpi"
        d.mkdir(parents=True, exist_ok=True)
        shutil.copy2(cfg["_dir"] / splash, d / "splash_logo.png")

    if cfg["features"]["push"]:
        src = cfg["_dir"] / cfg.get("firebase", {}).get("android", "google-services.json")
        shutil.copy2(src, dst / "app/google-services.json")
    return dst


def build(project: Path) -> None:
    gradlew = project / "gradlew"
    if not gradlew.exists():
        raise GeneratorError(
            f"{gradlew} yok. Şablona Gradle wrapper'ı ekleyin (gradle wrapper) veya build'i elle alın."
        )
    missing = [v for v in ("B2B_KEYSTORE_PATH", "B2B_KEYSTORE_PASSWORD", "B2B_KEY_ALIAS", "B2B_KEY_PASSWORD")
               if not os.environ.get(v)]
    if missing:
        raise GeneratorError("Release imzası için ortam değişkenleri eksik: " + ", ".join(missing))
    gradlew.chmod(0o755)
    subprocess.run([str(gradlew), "bundleRelease", "assembleRelease"], cwd=project, check=True)
