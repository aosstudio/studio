"""Stage the locked public inputs for a Layoutlib Java and resource build."""

from argparse import ArgumentParser
from base64 import b64decode
from io import BytesIO
from pathlib import Path
from shutil import copyfile
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from build_common.fetch import fetch_verified

ROOT = Path(__file__).resolve().parent.parent


def install_atf(source: Path, inputs: Path) -> None:
    layoutlib = source / "frameworks/layoutlib"
    patch = ROOT / "patches/layoutlib-public-atf.patch"
    apply = ["patch", "--batch", "--fuzz=0", "-p1", "-i", str(patch)]
    needs_patch = (
        subprocess.run(
            [*apply, "--forward", "--dry-run"], cwd=source, capture_output=True
        ).returncode
        == 0
    )
    if not needs_patch:
        subprocess.run([*apply, "--reverse", "--dry-run"], cwd=source, check=True)

    # The AAR also includes Espresso integrations that Layoutlib never loads.
    espresso = "com/google/android/apps/common/testing/accessibility/framework/integrations/espresso/"
    with TemporaryDirectory(prefix=".atf-", dir=layoutlib) as temporary:
        jar = Path(temporary) / "atf-4.1.1.jar"
        with ZipFile(jar, "w") as host:
            with (
                ZipFile(inputs / "atf-4.1.1.aar") as aar,
                ZipFile(BytesIO(aar.read("classes.jar"))) as classes,
            ):
                for member in classes.infolist():
                    if not member.filename.startswith(espresso):
                        host.writestr(member, classes.read(member))
            # ATF's public release calls BuildCompat when inspecting a View.
            with (
                ZipFile(inputs / "core-1.8.0.aar") as aar,
                ZipFile(BytesIO(aar.read("classes.jar"))) as classes,
            ):
                for name in ("BuildCompat", "BuildCompat$PrereleaseSdkCheck"):
                    member = classes.getinfo(f"androidx/core/os/{name}.class")
                    host.writestr(member, classes.read(member))
        license_file = Path(temporary) / "atf-4.1.1.LICENSE"
        license_file.write_bytes(
            (inputs / license_file.name).read_bytes()
            + b"\n\nAndroidX Core 1.8.0 BuildCompat\n"
            b"Copyright (C) 2016 The Android Open Source Project\n"
        )
        jar.replace(layoutlib / jar.name)
        license_file.replace(layoutlib / license_file.name)

    if needs_patch:
        subprocess.run([*apply, "--forward"], cwd=source, check=True)


def install_kotlin(source: Path, inputs: Path) -> None:
    kotlin = source / "external/kotlinc"
    (kotlin / "bin").mkdir(exist_ok=True)
    (kotlin / "lib").mkdir(exist_ok=True)
    with ZipFile(inputs / "kotlin-compiler-2.2.0.zip") as compiler:
        for name in (
            "bin/kotlinc",
            "lib/jvm-abi-gen.jar",
            "lib/kotlin-annotation-processing.jar",
            "lib/kotlin-annotations-jvm.jar",
            "lib/kotlin-compiler.jar",
            "lib/kotlin-reflect.jar",
            "lib/kotlin-script-runtime.jar",
            "lib/kotlin-stdlib-jdk7.jar",
            "lib/kotlin-stdlib-jdk8.jar",
            "lib/kotlin-stdlib.jar",
            "lib/kotlinx-coroutines-core-jvm.jar",
            "lib/annotations-13.0.jar",
            "lib/kotlin-preloader.jar",
            "lib/parcelize-compiler.jar",
            "lib/parcelize-runtime.jar",
        ):
            (kotlin / name).write_bytes(compiler.read(f"kotlinc/{name}"))
    (kotlin / "bin/kotlinc").chmod(0o755)
    copyfile(inputs / "trove4j-1.0.20200330.jar", kotlin / "lib/trove4j.jar")


def install_lint(source: Path, inputs: Path) -> None:
    lint = source / "prebuilts/cmdline-tools"
    lint.mkdir(parents=True, exist_ok=True)
    with ZipFile(inputs / "aosstudio-cmdline-tools-24.0-x86_64-linux-gnu.zip") as sdk:
        for member in sdk.infolist():
            if member.filename.startswith(
                (
                    "cmdline-tools/lib/analysis/",
                    "cmdline-tools/lib/lint/",
                    "cmdline-tools/lib/shared/",
                    "cmdline-tools/licenses/",
                )
            ):
                sdk.extract(member, lint)
    copyfile(ROOT / "patches/layoutlib-lint-classpath.bp", lint / "Android.bp")


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Prepared AOSP source directory")
    parser.add_argument("inputs", type=Path, help="Cache for the locked downloads")
    args = parser.parse_args()
    inputs = args.inputs.resolve()
    source = args.source.resolve(strict=True)
    for line in (ROOT / "locks/layoutlib-java.tsv").read_text().splitlines():
        name, digest, url = line.split("\t")
        fetch_verified(
            inputs / name,
            url,
            digest,
            transform=b64decode if name.endswith(".LICENSE") else None,
        )
    install_atf(source, inputs)
    install_kotlin(source, inputs)
    install_lint(source, inputs)


if __name__ == "__main__":
    main()
