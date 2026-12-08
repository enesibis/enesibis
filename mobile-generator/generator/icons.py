"""Tek bir 1024x1024 PNG'den Android ve iOS ikonlarını üretir."""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image

ANDROID_LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
# Adaptive icon katmanı 108dp; ikon ortadaki 72dp'lik güvenli alana sığmalı (yaklaşık %66).
ANDROID_ADAPTIVE = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}


def _flatten(im: Image.Image, bg: str) -> Image.Image:
    """Şeffaflığı arka plan rengiyle doldurur (iOS ve legacy Android ikonları alfa istemez)."""
    im = im.convert("RGBA")
    base = Image.new("RGBA", im.size, bg)
    base.alpha_composite(im)
    return base.convert("RGB")


def android_icons(src: Path, res_dir: Path, store_dir: Path, bg: str) -> list[Path]:
    out = []
    with Image.open(src) as raw:
        flat = _flatten(raw, bg)
        rgba = raw.convert("RGBA")
    for density, size in ANDROID_LEGACY.items():
        d = res_dir / f"mipmap-{density}"
        d.mkdir(parents=True, exist_ok=True)
        for name in ("ic_launcher.png", "ic_launcher_round.png"):
            p = d / name
            flat.resize((size, size), Image.LANCZOS).save(p, optimize=True)
            out.append(p)
    for density, size in ANDROID_ADAPTIVE.items():
        inner = round(size * 72 / 108)
        layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        off = (size - inner) // 2
        layer.alpha_composite(rgba.resize((inner, inner), Image.LANCZOS), (off, off))
        p = res_dir / f"mipmap-{density}" / "ic_launcher_foreground.png"
        layer.save(p, optimize=True)
        out.append(p)
    store_dir.mkdir(parents=True, exist_ok=True)
    store = store_dir / "play_icon_512.png"
    flat.resize((512, 512), Image.LANCZOS).save(store, optimize=True)
    out.append(store)
    return out


def ios_icons(src: Path, appiconset: Path, bg: str) -> list[Path]:
    """Xcode 14+ tek boyutlu AppIcon: 1024x1024, alfasız."""
    appiconset.mkdir(parents=True, exist_ok=True)
    with Image.open(src) as raw:
        flat = _flatten(raw, bg)
    p = appiconset / "AppIcon-1024.png"
    flat.save(p, optimize=True)
    contents = {
        "images": [{"filename": p.name, "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
        "info": {"author": "xcode", "version": 1},
    }
    (appiconset / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n", encoding="utf-8")
    return [p]
