#!/usr/bin/env python3
"""firma.json'dan Android ve iOS WebView projelerini üretir.

Kullanım:
  python generator/generate.py clients/tekkeliler/firma.json
  python generator/generate.py clients/tekkeliler/firma.json --platform android --build
  python generator/generate.py clients/tekkeliler/firma.json --bump
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import android  # noqa: E402
import ios  # noqa: E402
from common import OUTPUT, GeneratorError, build_values, check_leaks, load_config  # noqa: E402


def bump(cfg_path: Path) -> None:
    """versionCode/build +1, patch versiyonu +1; firma.json'a geri yazar."""
    data = json.loads(cfg_path.read_text(encoding="utf-8"))
    data["android"]["versionCode"] += 1
    data["ios"]["build"] = str(int(data["ios"]["build"]) + 1)
    for sec, key in (("android", "versionName"), ("ios", "version")):
        major, minor, patch = data[sec][key].split(".")
        data[sec][key] = f"{major}.{minor}.{int(patch) + 1}"
    cfg_path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Versiyon artırıldı: android {data['android']['versionName']} ({data['android']['versionCode']}), "
          f"ios {data['ios']['version']} ({data['ios']['build']})")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("config", type=Path)
    ap.add_argument("--platform", choices=["android", "ios", "all"], default="all")
    ap.add_argument("--build", action="store_true", help="Üretimden sonra release build al")
    ap.add_argument("--bump", action="store_true", help="Üretmeden önce versiyonu artır")
    ap.add_argument("--out", type=Path, default=OUTPUT)
    args = ap.parse_args()

    try:
        if args.bump:
            bump(args.config)
        cfg = load_config(args.config)
        values = build_values(cfg)
        out_root = args.out / cfg["clientKey"]
        platforms = ["android", "ios"] if args.platform == "all" else [args.platform]

        projects = {}
        for plat in platforms:
            mod = android if plat == "android" else ios
            projects[plat] = mod.generate(cfg, values, out_root)
            check_leaks(projects[plat])

        print(f"\n✔ {cfg['appName']} ({cfg['clientKey']})")
        for plat, path in projects.items():
            print(f"  {plat:8} {path}")
        print(f"  paket    {cfg['android']['packageName']} / {cfg['ios']['bundleId']}")
        print(f"  versiyon {cfg['android']['versionName']} ({cfg['android']['versionCode']})")
        print(f"  url      {cfg['baseUrl']}")
        print(f"  özellik  {', '.join(k for k, v in cfg['features'].items() if v) or '-'}")

        if args.build:
            if "android" in projects:
                android.build(projects["android"])
            if "ios" in projects:
                ios.build(projects["ios"], cfg)
    except GeneratorError as e:
        print(f"✘ {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
