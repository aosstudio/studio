"""Fetch and verify the inputs shared by local and hosted Studio builds."""

from argparse import ArgumentParser
from base64 import b64decode
from pathlib import Path
import re
import subprocess
import sys

from build_common.fetch import fetch_verified, sha256_file

ROOT = Path(__file__).resolve().parent.parent
GROUPS = {
    "source": ("source/",),
    "bootstrap": ("bazel/", "release/", "ubuntu/"),
    "layoutlib": ("layoutlib/",),
    "registries": ("registries/",),
    "maven": ("maven/",),
    "toolchains": ("toolchains/",),
    "workspace": ("workspace/",),
    "overrides": ("overrides/",),
}


def fetch_group(group: str, inputs: Path, locks: dict[str, str]) -> list[str]:
    def download(path: str, url: str) -> None:
        fetch_verified(inputs / path, url, locks[path])

    paths = [path for path in locks if path.startswith(GROUPS[group])]
    if not paths:
        raise ValueError(f"No locked inputs for {group}")

    if group == "bootstrap":
        for version in ("9.1.0", "9.3.0"):
            name = f"bazel_nojdk-{version}-linux-x86_64"
            download(
                f"bazel/{name}",
                f"https://github.com/bazelbuild/bazel/releases/download/{version}/{name}",
            )
            (inputs / "bazel" / name).chmod(0o755)
        for line in (ROOT / "locks/releases.tsv").read_text().splitlines():
            repo, name, digest, url = line.split("\t")
            path = f"release/{name}"
            if (
                digest != f"sha256:{locks[path]}"
                or url
                != f"https://github.com/aosstudio/{repo}/releases/download/latest/{name}"
            ):
                raise ValueError(f"Inconsistent release lock for {repo}")
            download(path, url)
        for line in (ROOT / "locks/ubuntu-downloads.tsv").read_text().splitlines():
            path, archive = line.split("\t")
            if not path.startswith("ubuntu/") or not archive.startswith("pool/"):
                raise ValueError(f"Invalid Ubuntu input {path}")
            download(path, f"https://archive.ubuntu.com/ubuntu/{archive}")
    elif group in ("source", "layoutlib", "registries"):
        script = "fetch-sources.sh" if group == "source" else f"fetch-{group}.sh"
        subprocess.run(["bash", ROOT / "scripts" / script, inputs], check=True)
        if group == "source":
            (path,) = [name for name in paths if name.startswith("source/jbr-")]
            revision = Path(path).name.removeprefix("jbr-").removesuffix(".tar.gz")
            download(
                path,
                f"https://codeload.github.com/JetBrains/JetBrainsRuntime/tar.gz/{revision}",
            )
        if group == "layoutlib":
            origin = "https://android.googlesource.com/platform/external/noto-fonts/+/ccb4a70ee63245e2f48b15d188e408427bc8616d"
            for source, name in (
                ("emoji-compat/LICENSE_OFL", "emoji-compat.LICENSE_OFL"),
                ("emoji-compat/LICENSE_UNICODE", "emoji-compat.LICENSE_UNICODE"),
                ("notosanshanifirohingya/NOTICE", "notosanshanifirohingya.NOTICE"),
            ):
                path = f"layoutlib/{name}"
                fetch_verified(
                    inputs / path,
                    f"{origin}/{source}?format=TEXT",
                    locks[path],
                    transform=b64decode,
                )
    elif not all(
        (inputs / path).is_file() and sha256_file(inputs / path) == locks[path]
        for path in paths
    ):
        subprocess.run(
            [sys.executable, ROOT / "scripts/fetch-file-set.py", group, inputs],
            check=True,
        )

    for path in paths:
        if not (inputs / path).is_file() or sha256_file(inputs / path) != locks[path]:
            raise ValueError(f"SHA-256 mismatch for {inputs / path}")
    return paths


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("group", choices=(*GROUPS, "host-native", "host-sdk", "all"))
    parser.add_argument("inputs", nargs="?", type=Path, default=ROOT / "out/inputs")
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--host", help="Linux host triplet for the verification SDK")
    args = parser.parse_args()
    if args.host and args.group != "host-sdk":
        parser.error("--host is only used with host-sdk")
    inputs = args.inputs.resolve()
    inputs.mkdir(parents=True, exist_ok=True)
    fs_type = subprocess.check_output(
        ["findmnt", "-no", "FSTYPE", "-T", inputs], text=True
    ).strip()
    if fs_type in {"tmpfs", "ramfs"}:
        raise ValueError(f"Use a disk-backed path for {inputs}")
    paths = []
    if args.group == "host-native":
        for line in (ROOT / "locks/host-native.tsv").read_text().splitlines():
            digest, path, url = line.split("\t")
            fetch_verified(inputs / path, url, digest)
            paths.append(path)
    elif args.group == "host-sdk":
        if not args.host or not re.fullmatch(
            r"(aarch64|x86_64)-linux-(gnu|musl)", args.host
        ):
            parser.error("host-sdk requires a Linux --host triplet")
        for line in (ROOT / "locks/host-sdk.tsv").read_text().splitlines():
            triplet, name, digest = line.split("\t")
            if triplet == args.host:
                path = f"release/{name}"
                fetch_verified(
                    inputs / path,
                    f"https://github.com/aosstudio/sdk/releases/download/latest/{name}",
                    digest,
                )
                paths.append(path)
        if len(paths) != 1:
            raise ValueError(f"Expected one SDK release lock for {args.host}")
    else:
        locks = {
            path: digest
            for digest, path in (
                line.split()
                for line in (ROOT / "locks/inputs.sha256").read_text().splitlines()
            )
        }
        groups = tuple(GROUPS) if args.group == "all" else (args.group,)
        paths = [path for group in groups for path in fetch_group(group, inputs, locks)]
    if args.archive:
        archive = args.archive.resolve()
        archive.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["tar", "-cf", archive, "-C", inputs, "--", *paths], check=True)


if __name__ == "__main__":
    main()
