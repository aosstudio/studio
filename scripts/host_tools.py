"""Install CIDR, its Android debug servers and the Profiler host tools."""

from argparse import ArgumentParser
from hashlib import file_digest
from pathlib import Path
import shutil
import tarfile
from zipfile import ZipFile

LOCKS = Path(__file__).resolve().parents[1] / "locks"
ABIS = ("arm64-v8a", "armeabi-v7a", "x86", "x86_64")


def assets(host: str) -> list[tuple[str, str, str]]:
    selected = []
    for line in (LOCKS / "host-tools.tsv").read_text().splitlines():
        target, repo, name, digest = line.split("\t")
        if target in ("all", host):
            selected.append((repo, name, digest))
    # Reuse the build NDK on the bootstrap host.
    if host == "x86_64-linux-gnu":
        for line in (LOCKS / "releases.tsv").read_text().splitlines():
            repo, name, checksum, _ = line.split("\t")
            if repo == "ndk":
                selected.append((repo, name, checksum.removeprefix("sha256:")))
    if len(selected) != 5 + len(ABIS):
        raise ValueError(f"Incomplete host tool locks for {host}")
    return selected


def install_perfetto(path: Path, app: Path, suffix: str) -> None:
    # Linux assembly supplies the shared runtime for both executables.
    android = app / "plugins/android"
    with tarfile.open(path) as archive:
        for tool in ("traceconv", "trace_processor_daemon"):
            archive.extract(
                f"{tool}/{tool}{suffix}", android / "resources", filter="data"
            )
        for member in archive:
            if member.name.startswith("license/") and member.isfile():
                archive.extract(member, android / "licenses/perfetto", filter="data")


def install(host: str, inputs: Path, app: Path) -> None:
    plugin = app / "plugins/android-ndk"
    debugger = plugin / "resources/lldb"
    suffix = ".exe" if host.endswith("-windows") else ""
    (plugin / "lib").mkdir(parents=True)
    for repo, name, digest in assets(host):
        path = inputs / "release" / name
        with path.open("rb") as stream:
            if file_digest(stream, "sha256").hexdigest() != digest:
                raise ValueError(f"SHA-256 mismatch for {name}")
        if repo == "cidr":
            shutil.copyfile(path, plugin / "lib/android-ndk.jar")
        elif repo == "perfetto":
            install_perfetto(path, app, suffix)
        elif repo == "ndk":
            tool = "llvm-symbolizer" + suffix
            with ZipFile(path) as ndk:
                (member,) = [p for p in ndk.namelist() if p.endswith("/bin/" + tool)]
                binary = debugger / "bin" / tool
                binary.parent.mkdir(parents=True, exist_ok=True)
                binary.write_bytes(ndk.read(member))
                binary.chmod(0o755)
                notice = debugger / "share/licenses/llvm-symbolizer.txt"
                notice.parent.mkdir(parents=True, exist_ok=True)
                notice.write_bytes(
                    ndk.read(member.split("/")[0] + "/licenses/llvm.txt")
                )
        else:
            if name.startswith("aosstudio-clang-tools-"):
                destination = plugin / "clang"
            elif name.startswith("aosstudio-lldb-server-"):
                abi = name.split("-android-")[1].removesuffix(".tar.gz")
                destination = debugger / "android" / abi
            else:
                destination = debugger
            with tarfile.open(path) as archive:
                archive.extractall(destination, filter="data")


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("host")
    parser.add_argument("inputs", type=Path)
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    install(args.host, args.inputs, args.app)
