"""Platformdan bağımsız yardımcılar: config yükleme/doğrulama, placeholder, kopyalama, sızıntı kontrolü."""
from __future__ import annotations

import json
import re
import shutil
from pathlib import Path
from urllib.parse import urlparse

import jsonschema
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
TEMPLATES = ROOT / "templates"
OUTPUT = ROOT / "output"

# Placeholder değiştirilecek metin dosyaları. Geri kalan her şey binary kabul edilip olduğu gibi kopyalanır.
TEXT_SUFFIXES = {
    ".kt", ".java", ".kts", ".gradle", ".xml", ".json", ".properties", ".pro", ".txt", ".md",
    ".swift", ".plist", ".pbxproj", ".storyboard", ".xcconfig", ".entitlements", ".strings", ".yml", ".yaml",
}

# Çıktıda kalmaması gereken şablon izleri.
TEMPLATE_MARKERS = ["{{", "__PACKAGE_DIR__", "com.b2bstore.template", "b2bstore-template"]

PLACEHOLDER_RE = re.compile(r"\{\{([A-Z0-9_]+)\}\}")
BLOCK_RE = re.compile(r"\{\{#if ([A-Z0-9_]+)\}\}\n?(.*?)\{\{/if\}\}\n?", re.S)


class GeneratorError(Exception):
    pass


def _apply_defaults(schema: dict, data: dict) -> None:
    for key, sub in schema.get("properties", {}).items():
        if key not in data:
            if "default" in sub:
                data[key] = sub["default"]
            elif key in ("features", "firebase"):
                data[key] = {}
        if sub.get("type") == "object" and isinstance(data.get(key), dict):
            _apply_defaults(sub, data[key])


def load_config(path: Path) -> dict:
    cfg = json.loads(path.read_text(encoding="utf-8"))
    schema = json.loads((Path(__file__).parent / "schema.json").read_text(encoding="utf-8"))
    errors = sorted(jsonschema.Draft202012Validator(schema).iter_errors(cfg), key=lambda e: list(e.path))
    if errors:
        msg = "\n".join(f"  - {'/'.join(map(str, e.path)) or '(kök)'}: {e.message}" for e in errors)
        raise GeneratorError(f"{path} geçersiz:\n{msg}")
    _apply_defaults(schema, cfg)
    cfg["_dir"] = path.parent.resolve()
    cfg["_path"] = path.resolve()

    # Şemanın ifade edemediği kontroller
    host = urlparse(cfg["baseUrl"]).hostname
    if host not in cfg["allowedHosts"]:
        raise GeneratorError(f"baseUrl host'u ({host}) allowedHosts içinde olmalı")
    icon = cfg["_dir"] / cfg["branding"]["icon"]
    if not icon.is_file():
        raise GeneratorError(f"İkon bulunamadı: {icon}")
    with Image.open(icon) as im:
        if im.size != (1024, 1024):
            raise GeneratorError(f"İkon 1024x1024 olmalı, {im.size[0]}x{im.size[1]} bulundu: {icon}")
    if cfg["features"]["push"]:
        for plat, default in (("android", "google-services.json"), ("ios", "GoogleService-Info.plist")):
            f = cfg["_dir"] / cfg.get("firebase", {}).get(plat, default)
            if not f.is_file():
                raise GeneratorError(f"features.push açık ama Firebase dosyası yok: {f}")
    return cfg


def hex_to_argb(color: str) -> str:
    return "#FF" + color.lstrip("#").upper()


def build_values(cfg: dict) -> dict[str, str]:
    a, i, b, f = cfg["android"], cfg["ios"], cfg["branding"], cfg["features"]
    values = {
        "CLIENT_KEY": cfg["clientKey"],
        "APP_NAME": cfg["appName"],
        "SHORT_NAME": cfg["shortName"],
        "BASE_URL": cfg["baseUrl"],
        "BASE_HOST": urlparse(cfg["baseUrl"]).hostname,
        "ALLOWED_HOSTS_KT": ", ".join(f'\\"{h}\\"' for h in cfg["allowedHosts"]),
        "ALLOWED_HOSTS_SWIFT": ", ".join(f'"{h}"' for h in cfg["allowedHosts"]),
        "PACKAGE_NAME": a["packageName"],
        "VERSION_NAME": a["versionName"],
        "VERSION_CODE": str(a["versionCode"]),
        "MIN_SDK": str(a["minSdk"]),
        "TARGET_SDK": str(a["targetSdk"]),
        "IOS_BUNDLE_ID": i["bundleId"],
        "IOS_VERSION": i["version"],
        "IOS_BUILD": i["build"],
        "IOS_TEAM_ID": i.get("teamId", ""),
        "IOS_DEPLOYMENT_TARGET": i["deploymentTarget"],
        "PRIMARY_COLOR": b["primaryColor"].upper(),
        "PRIMARY_COLOR_ARGB": hex_to_argb(b["primaryColor"]),
        "ICON_BACKGROUND": b["iconBackground"].upper(),
        "SPLASH_BACKGROUND": b["splashBackground"].upper(),
        "LIGHT_STATUS_BAR": "true" if b["statusBarStyle"] == "dark" else "false",
        "IOS_STATUS_BAR_STYLE": "UIStatusBarStyleLightContent" if b["statusBarStyle"] == "light" else "UIStatusBarStyleDarkContent",
    }
    for name, on in f.items():
        key = "FEATURE_" + re.sub(r"(?<!^)([A-Z])", r"_\1", name).upper()
        values[key] = "true" if on else "false"
    return values


def render_text(text: str, values: dict[str, str], src: Path) -> str:
    def block(m: re.Match) -> str:
        if m.group(1) not in values:
            raise GeneratorError(f"{src}: bilinmeyen koşul {m.group(1)}")
        return m.group(2) if values[m.group(1)] == "true" else ""

    text = BLOCK_RE.sub(block, text)

    def repl(m: re.Match) -> str:
        if m.group(1) not in values:
            raise GeneratorError(f"{src}: bilinmeyen placeholder {{{{{m.group(1)}}}}}")
        return values[m.group(1)]

    return PLACEHOLDER_RE.sub(repl, text)


def render_tree(src_root: Path, dst_root: Path, values: dict[str, str], path_map=lambda p: p) -> list[Path]:
    """Şablonu kopyalar; metin dosyalarında placeholder'ları doldurur. path_map ile klasör adları değiştirilebilir."""
    if dst_root.exists():
        shutil.rmtree(dst_root)
    written = []
    for src in sorted(src_root.rglob("*")):
        if src.is_dir() or src.name == ".DS_Store":
            continue
        rel = path_map(src.relative_to(src_root))
        dst = dst_root / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        if src.suffix in TEXT_SUFFIXES:
            dst.write_text(render_text(src.read_text(encoding="utf-8"), values, src), encoding="utf-8")
        else:
            shutil.copy2(src, dst)
        written.append(dst)
    return written


def check_leaks(root: Path, extra_markers: list[str] = ()) -> None:
    """Çıktıda placeholder veya şablon kimliği kalmışsa hata verir."""
    problems = []
    markers = TEMPLATE_MARKERS + list(extra_markers)
    for p in root.rglob("*"):
        if any(m in str(p.relative_to(root)) for m in markers):
            problems.append(f"{p}: yol şablon izi içeriyor")
        if p.is_file() and p.suffix in TEXT_SUFFIXES:
            text = p.read_text(encoding="utf-8", errors="replace")
            for m in markers:
                if m in text:
                    line = text[: text.index(m)].count("\n") + 1
                    problems.append(f"{p}:{line}: '{m}' kalmış")
    if problems:
        raise GeneratorError("Son kontrol başarısız:\n  " + "\n  ".join(problems))
