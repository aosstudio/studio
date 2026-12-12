# SPDX-License-Identifier: Apache-2.0
# /// script
# requires-python = ">=3.14,<3.15"
# dependencies = ["Pillow==13.0.0"]
# ///
"""Render AOSStudio's splash from the pinned Rabbit 2 stable Retina artwork."""

from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from subprocess import run

from PIL import Image, ImageDraw, ImageFont, PngImagePlugin, __version__, features

SOURCE_SHA256 = "6ba97e210222bb8bdb51042322af58c2aa3a5d11db312a002c66be65b30365f4"
FONT_SHA256 = "78a843fade9d4612a5567302fb595b56976eb5fcebf4fea5a5912d638bafcde3"
ASSETS = Path(__file__).resolve().parents[1] / "assets"
FONT = ASSETS / "fonts/Inter-SemiBold.ttf"


def render(source: Path, output: Path) -> None:
    if sha256(source.read_bytes()).hexdigest() != SOURCE_SHA256:
        raise ValueError("Expected the locked Rabbit 2 stable Retina artwork")
    if sha256(FONT.read_bytes()).hexdigest() != FONT_SHA256:
        raise ValueError("Expected Inter SemiBold 4.1")
    if (
        __version__ != "13.0.0"
        or features.version_module("freetype2") != "2.14.3"
        or features.version("zlib") != "1.3.1.zlib-ng"
    ):
        raise RuntimeError(
            "Use the official Pillow 13.0.0 wheel with FreeType and zlib-ng"
        )

    with Image.open(source) as original:
        image = original.copy()
        profile = original.info.get("icc_profile")
    if not isinstance(profile, bytes):
        raise ValueError("The source PNG has no embedded color profile")
    image.info.clear()

    # Both patches lie entirely inside the original white title area.
    image.paste("white", (820, 34, 901, 117))
    image.paste("white", (904, 41, 1250, 150))
    font = ImageFont.truetype(str(FONT), size=54, layout_engine=ImageFont.Layout.BASIC)
    draw = ImageDraw.Draw(image)
    title_position = (1242, 57)
    title = "AOSStudio"
    left, top, _, bottom = draw.textbbox(title_position, title, font=font, anchor="rt")
    logo_png = run(
        ["rsvg-convert", str(ASSETS / "logo.svg")], capture_output=True, check=True
    ).stdout
    with Image.open(BytesIO(logo_png)) as product_logo:
        logo = product_logo.convert("RGBA").resize((80, 80), Image.Resampling.LANCZOS)
    logo_position = (
        round(left) - 14 - logo.width,
        round(top + bottom - logo.height) // 2,
    )
    image.paste(logo, logo_position, logo)
    draw.text(title_position, title, font=font, fill="#182129", anchor="rt")

    metadata = PngImagePlugin.PngInfo()
    metadata.add_text("Copyright", "Copyright (C) The Android Open Source Project")
    metadata.add_text(
        "Comment",
        "Modified by AOSStudio: replaced the upper branding. Apache License 2.0. "
        "Replacement lettering uses Inter 4.1 under the SIL Open Font License 1.1.",
    )

    output.mkdir(parents=True, exist_ok=True)
    image.save(
        output / "splash@2x.png",
        icc_profile=profile,
        pnginfo=metadata,
        compress_level=9,
    )
    image.resize((640, 400), Image.Resampling.LANCZOS).save(
        output / "splash.png", icc_profile=profile, pnginfo=metadata, compress_level=9
    )


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Locked stable/studio_splash@2x.png")
    parser.add_argument("output", type=Path, help="Output directory")
    args = parser.parse_args()
    render(args.source, args.output)


if __name__ == "__main__":
    main()
