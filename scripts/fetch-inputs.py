"""Fetch and verify the inputs shared by local and hosted Studio builds."""

from argparse import ArgumentParser
from base64 import b64decode
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

from build_common.fetch import fetch_verified, sha256_file
import cidr
import studio_sdk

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


def release_base(repo: str, tag: str) -> str:
    if not re.fullmatch(r"v[0-9][0-9A-Za-z._+-]*(?:%2B[0-9]+)?-[1-9][0-9]*", tag):
        raise ValueError(f"Invalid release tag for {repo}")
    return f"https://github.com/aosstudio/{repo}/releases/download/{tag}"


def releases() -> dict[str, tuple[str, str, str]]:
    result = {}
    for line in (ROOT / "locks/releases.tsv").read_text().splitlines():
        repo, name, digest, url = line.split("\t")
        base, _, asset = url.rpartition("/")
        if asset != name or base != release_base(repo, base.rpartition("/")[2]):
            raise ValueError(f"Invalid release URL for {repo}")
        result[repo] = (name, digest, base)
    return result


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
        for repo, (name, digest, base) in releases().items():
            path = f"release/{name}"
            if digest != f"sha256:{locks[path]}":
                raise ValueError(f"Inconsistent release lock for {repo}")
            download(path, f"{base}/{name}")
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


def fetch_host_native_inputs(
    inputs: Path, prefixes: tuple[str, ...] = ("",)
) -> list[str]:
    paths: list[str] = []
    for line in (ROOT / "locks/host-native.tsv").read_text().splitlines():
        digest, path, url = line.split("\t")
        if path.startswith(prefixes):
            fetch_verified(inputs / path, url, digest)
            paths.append(path)
    return paths


def fetch_layoutlib_runtime(inputs: Path, host: str) -> list[str]:
    components: tuple[str, ...]
    if host == "x86_64-windows":
        # The Windows x64 Maven runtime is locked in host-native.tsv.
        return []
    if host == "aarch64-windows":
        components = (host,)
    elif host in ("aarch64-macos", "x86_64-macos"):
        components = ("common", "macos")
    elif re.fullmatch(r"(aarch64|x86_64)-linux-(gnu|musl)", host):
        components = ("common", host)
    else:
        raise ValueError(f"Unsupported Layoutlib host: {host}")

    tag = (ROOT / "locks/layoutlib-release").read_text().strip()
    base = release_base("layoutlib", tag)
    version = tag[1:].rsplit("-", 1)[0]
    locks = dict(
        line.split()
        for line in (ROOT / "locks/layoutlib-runtime.tsv").read_text().splitlines()
    )
    paths = []
    for component in components:
        name = f"aosstudio-layoutlib-{version}-{component}.tar.zst"
        path = f"layoutlib-runtime/{component}.tar.zst"
        fetch_verified(inputs / path, f"{base}/{name}", locks[component])
        paths.append(path)
    return paths


def fetch_macos_inputs(inputs: Path) -> list[str]:
    paths: list[str] = []
    for line in (ROOT / "locks/macos-inputs.tsv").read_text().splitlines():
        digest, path, origin = line.split("\t")
        target = inputs / path
        if origin.startswith("artifact:"):
            if not (target.is_file() and sha256_file(target) == digest):
                artifact = origin.removeprefix("artifact:")
                if not artifact.isdecimal():
                    raise ValueError(f"Invalid Studio artifact ID: {artifact}")
                with TemporaryDirectory(
                    prefix=".studio-artifact-", dir=inputs
                ) as directory:
                    temporary = Path(directory) / target.name
                    with temporary.open("wb") as payload:
                        subprocess.run(
                            [
                                "gh",
                                "api",
                                f"repos/aosstudio/studio/actions/artifacts/{artifact}/zip",
                                "--allow-escape-sequences",
                            ],
                            stdout=payload,
                            check=True,
                        )
                    if sha256_file(temporary) != digest:
                        raise ValueError(f"SHA-256 mismatch for {path}")
                    temporary.replace(target)
        else:
            transform = b64decode if origin.endswith("?format=TEXT") else None
            fetch_verified(target, origin, digest, transform=transform)
        paths.append(path)
    paths.extend(fetch_host_native_inputs(inputs, ("ffmpeg-", "ffmpeg/", "javacpp/")))
    return paths


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument(
        "group",
        choices=(
            *GROUPS,
            "layoutlib-runtime",
            "host-native",
            "host-sdk",
            "cidr",
            "macos",
            "windows",
            "all",
        ),
    )
    parser.add_argument("inputs", nargs="?", type=Path, default=ROOT / "out/inputs")
    parser.add_argument("--archive", type=Path)
    parser.add_argument(
        "--host", help="Host triplet for the verification SDK, Layoutlib or CIDR"
    )
    args = parser.parse_args()
    if args.host and args.group not in ("host-sdk", "layoutlib-runtime", "cidr"):
        parser.error("--host is only used with host-sdk, layoutlib-runtime or cidr")
    inputs = args.inputs.resolve()
    inputs.mkdir(parents=True, exist_ok=True)
    if sys.platform.startswith("linux"):
        fs_type = subprocess.check_output(
            ["findmnt", "-no", "FSTYPE", "-T", inputs], text=True
        ).strip()
        if fs_type in {"tmpfs", "ramfs"}:
            raise ValueError(f"Use a disk-backed path for {inputs}")
    paths = []
    if args.group == "host-native":
        paths = fetch_host_native_inputs(
            inputs,
            (
                "jna-",
                "pty4j-",
                "sqlite/",
                "skiko-",
                "skia-",
                "wuffs/",
                "vma/",
                "ffmpeg",
                "javacpp/",
            ),
        )
    elif args.group == "windows":
        paths = fetch_host_native_inputs(
            inputs, ("ffmpeg-", "ffmpeg/", "javacpp/", "windows/", "layoutlib-windows/")
        )
    elif args.group == "macos":
        paths = fetch_macos_inputs(inputs)
    elif args.group == "layoutlib-runtime":
        if not args.host:
            parser.error("layoutlib-runtime requires a --host triplet")
        paths = fetch_layoutlib_runtime(inputs, args.host)
    elif args.group == "host-sdk":
        if not args.host or not re.fullmatch(
            r"(aarch64|x86_64)-(linux-(gnu|musl)|macos)", args.host
        ):
            parser.error("host-sdk requires a supported --host triplet")
        paths = studio_sdk.fetch(inputs, args.host)
    elif args.group == "cidr":
        if not args.host:
            parser.error("cidr requires a --host triplet")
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
        if "bootstrap" in groups:
            paths.extend(studio_sdk.fetch(inputs, "x86_64-linux-gnu"))
        if args.group == "all":
            paths.extend(fetch_layoutlib_runtime(inputs, "x86_64-linux-gnu"))
    if args.group in ("cidr", "all"):
        bases = {}
        for line in (ROOT / "locks/cidr-releases.tsv").read_text().splitlines():
            repo, tag = line.split("\t")
            bases[repo] = release_base(repo, tag)
        # All host symbolizers must come from the same release as the build NDK.
        bases["ndk"] = releases()["ndk"][2]
        for repo, name, digest in cidr.assets(args.host or "x86_64-linux-gnu"):
            path = f"release/{name}"
            if path not in paths:
                fetch_verified(inputs / path, f"{bases[repo]}/{name}", digest)
                paths.append(path)
    if args.archive:
        archive = args.archive.resolve()
        archive.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["tar", "-cf", archive, "-C", inputs, "--", *paths], check=True)


if __name__ == "__main__":
    main()
