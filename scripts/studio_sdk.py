"""Fetch Studio's SDK packages and prepare an offline repository for verification."""

from argparse import ArgumentParser
from importlib import import_module
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "sdk/scripts"), str(ROOT / "build-common/python")]
sdk = import_module("inputs")


def fetch(inputs: Path, host: str) -> list[str]:
    os.environ["SDK_HOST"] = host
    packages = [
        (inputs / "release" / entry["name"], entry)
        for entry in sdk.release()["components"].values()
        if "package" in entry
    ]
    sdk.fetch_all(packages)
    return [str(path.relative_to(inputs)) for path, _ in packages]


def install(inputs: Path, feed: Path, destination: Path) -> None:
    lock = sdk.release()
    feed.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination) as temporary:
        stage = Path(temporary)
        for entry in lock["components"].values():
            if "package" not in entry:
                continue
            archive = feed / entry["name"]
            shutil.copyfile(inputs / "release" / archive.name, archive)
            if sdk.sha256_file(archive) != entry["sha256"]:
                raise ValueError(f"SHA-256 mismatch for {archive.name}")
            subprocess.run(["unzip", "-q", archive, "-d", stage], check=True)
        platform = stage / f"android-{lock['series']}" / "android.jar"
        if not platform.stat().st_size or not os.access(
            stage / "cmdline-tools/bin/sdkmanager", os.X_OK
        ):
            raise ValueError("Missing Android platform or executable SDK Manager")
        for package in lock["default_packages"]:
            path = Path(*package.split(";"))
            source = path.name if path.parent.name == "platforms" else path.parts[0]
            target = destination / path
            target.parent.mkdir(exist_ok=True)
            (stage / source).rename(target)
    import_module("assemble_sdk").write_indexes(feed, lock)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("inputs", type=Path)
    parser.add_argument("feed", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    install(args.inputs, args.feed, args.destination)
