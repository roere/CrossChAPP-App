"""Package the approved CrossChAPP master logo at platform-required sizes.

Only resize/pad the same artwork; do not generate or retouch its shapes/text.
The user explicitly approved local Python/Pillow sizing on 24 December 2026.
"""

import json
from pathlib import Path

from PIL import Image, ImageOps


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/branding/crosschapp_mark.png"


def icon(size: int, content_fraction: float = 1.0, transparent: bool = False) -> Image.Image:
    source = Image.open(SOURCE).convert("RGBA")
    edge = round(size * content_fraction)
    artwork = ImageOps.contain(source, (edge, edge), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (size, size), (255, 255, 255, 0 if transparent else 255))
    canvas.alpha_composite(artwork, ((size - artwork.width) // 2, (size - artwork.height) // 2))
    return canvas if transparent else canvas.convert("RGB")


def main() -> None:
    for density, scale in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
        directory = ROOT / "android/app/src/main/res" / f"mipmap-{density}"
        directory.mkdir(parents=True, exist_ok=True)
        icon(round(48 * scale)).save(directory / "ic_launcher.png")
        # Preserve the master's transparent padding inside the adaptive safe area.
        icon(round(108 * scale), 64 / 108, transparent=True).save(directory / "ic_launcher_foreground.png")
    ios = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    contents = json.loads((ios / "Contents.json").read_text()) if ios.is_dir() else {'images': []}
    sizes = {}
    for item in contents["images"]:
        size = round(float(item["size"].split("x")[0]) * float(item["scale"].removesuffix("x")))
        sizes[item["filename"]] = size
    for name, size in sizes.items():
        icon(size).save(ios / name)  # iOS requires opaque app icons.
    launch = ROOT / "ios/Runner/Assets.xcassets/LaunchImage.imageset"
    if launch.is_dir():
        for scale, suffix in [(1, ''), (2, '@2x'), (3, '@3x')]:
            icon(168 * scale).save(launch / ('LaunchImage' + suffix + '.png'))
    catalogs = [p for p in [ROOT / 'fastlane/metadata/android',
                          ROOT / 'distribution/fdroid-official/fastlane/metadata/android'] if p.is_dir()]
    for locale in ["de-DE", "en-US"]:
        directories = [p / locale / 'images' for p in catalogs]
        own = ROOT / "distribution/fdroid/metadata/de.koenigsforst.bni_app" / locale
        if own.is_dir(): directories.append(own)
        for directory in directories:
            directory.mkdir(parents=True, exist_ok=True)
            icon(512).save(directory / "icon.png")
    print(f"Packaged approved logo: 10 Android icons and {len(sizes)} iOS icons; updated available catalog icons.")


if __name__ == "__main__":
    main()
