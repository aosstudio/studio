# SPDX-License-Identifier: Apache-2.0
# /// script
# requires-python = ">=3.14,<3.15"
# dependencies = ["Pillow==13.0.0"]
# ///
"""Render the AOSStudio splash screens and Windows launcher icon."""

from argparse import ArgumentParser
from base64 import b64decode
from io import BytesIO
from pathlib import Path
from subprocess import run
from urllib.parse import quote

from build_common.fetch import fetch_verified
from PIL import Image, ImageDraw, ImageFont, PngImagePlugin, __version__, features

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
SOURCE_SHA256 = "6ba97e210222bb8bdb51042322af58c2aa3a5d11db312a002c66be65b30365f4"
FONT_SHA256 = "0dc98e8aa59585394880f25ab89e6d915ad5134522e961b046ca51fad3a18255"


def render(source: Path, font_file: Path, output: Path) -> None:
    freetype = features.version_module("freetype2")
    zlib_ng = features.version_feature("zlib_ng")
    if (__version__, freetype, zlib_ng) != ("13.0.0", "2.14.3", "2.3.3"):
        raise RuntimeError(
            f"Found Pillow {__version__}, FreeType {freetype}, and zlib-ng {zlib_ng}. "
            "Use Pillow 13.0.0 with FreeType 2.14.3 and zlib-ng 2.3.3."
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
    font = ImageFont.truetype(
        str(font_file), size=54, layout_engine=ImageFont.Layout.BASIC
    )
    draw = ImageDraw.Draw(image)
    title_position = (1242, 57)
    title = "AOSStudio"
    left, top, _, bottom = draw.textbbox(title_position, title, font=font, anchor="rt")
    logo_png = run(
        ["rsvg-convert", str(ASSETS / "logo.svg")], capture_output=True, check=True
    ).stdout
    output.mkdir(parents=True, exist_ok=True)
    with Image.open(BytesIO(logo_png)) as product_logo:
        product_logo.save(
            output / "aosstudio.ico",
            sizes=[(n, n) for n in (16, 20, 24, 32, 40, 48, 64, 80, 96, 128, 256)],
        )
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
        "Replacement lettering uses Inter 4.0 under the SIL Open Font License 1.1.",
    )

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
    parser.add_argument("inputs", type=Path, help="Directory for the verified sources")
    parser.add_argument("output", type=Path, help="Output directory")
    args = parser.parse_args()

    projects = {
        project: (revision, origin)
        for project, revision, origin, _, _ in (
            row.split("\t")
            for row in (ROOT / "locks/projects.tsv").read_text().splitlines()
        )
    }
    source = args.inputs / "studio_splash@2x.png"
    font = args.inputs / "Inter-SemiBold.ttf"
    jewel_fonts = (
        "platform/jewel/int-ui/int-ui-standalone/src/main/resources/fonts/inter"
    )
    for target, project, member, digest in (
        (source, "tools/adt/idea", f"studio/stable/{source.name}", SOURCE_SHA256),
        (font, "tools/idea", f"{jewel_fonts}/{font.name}", FONT_SHA256),
    ):
        revision, origin = projects[project]
        fetch_verified(
            target,
            f"{origin}/+/{revision}/{quote(member)}?format=TEXT",
            digest,
            transform=b64decode,
        )
    render(source, font, args.output)


if __name__ == "__main__":
    main()
