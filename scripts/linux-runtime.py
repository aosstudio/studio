"""Package Studio's Linux host binaries independently of the Android device tools."""

from argparse import ArgumentParser
from collections.abc import Iterator
import os
from pathlib import Path
import re
import subprocess

from build_common.elf import LOADERS, check_elf, elf_files
from build_common.linux_runtime import install

SHARED_LLVM = ("libLLVM.so.23.1", "libclang-cpp.so.23.1")


def build_id(path: Path) -> str:
    notes = subprocess.check_output(
        ["readelf", "-nW", path], text=True, env=os.environ | {"LC_ALL": "C"}
    )
    match = re.search(r"Build ID: ([0-9a-f]+)", notes)
    if not match:
        raise ValueError(f"Missing ELF build ID in {path}")
    return match[1]


def share_llvm(app: Path) -> None:
    # The standalone tools have different RUNPATHs for the same Alpine builds.
    # The runtime bundler will resolve both consumers against the IDE's lib/.
    plugin = app / "plugins/android-ndk"
    clang = plugin / "clang/lib"
    lldb = plugin / "resources/lldb/lib"
    for name in SHARED_LLVM:
        if build_id(clang / name) != build_id(lldb / name):
            raise ValueError(f"Clang and LLDB use different builds of {name}")
        if (app / "lib" / name).exists():
            raise FileExistsError(app / "lib" / name)
    for name in SHARED_LLVM:
        (lldb / name).rename(app / "lib" / name)
        (clang / name).unlink()


def host_files(app: Path) -> Iterator[Path]:
    for directory in (
        "bin",
        "jbr",
        "lib",
        "plugins/android/resources/native",
        "plugins/android-ndk/clang",
        "plugins/android-ndk/resources/lldb",
    ):
        for binary in elf_files(app / directory):
            if not binary.is_relative_to(
                app / "plugins/android-ndk/resources/lldb/android"
            ):
                yield binary
    for tool in ("traceconv", "trace_processor_daemon"):
        yield app / "plugins/android/resources" / tool / tool


def jar_dependencies(host: str) -> list[str]:
    # The JavaCPP, ATK and Gradle libraries are extracted from JARs at runtime.
    libraries = ["libstdc++.so.6"]
    if host.endswith("-gnu"):
        libraries.extend(["libatk-bridge-2.0.so.0", "libncursesw.so.6"])
    if host == "x86_64-linux-gnu":
        libraries.extend(["libpulse.so.0", "libva-drm.so.2", "libxcb-shm.so.0"])
    else:
        libraries.append("libaom.so.3")
    return libraries


def configure_launcher(launcher: Path, operation: str, runtime: str) -> None:
    # JavaCPP extracts JNI libraries outside the IDE. Some have their own RUNPATH
    # and need libstdc++ already loaded. Others inherit the launcher's RPATH.
    subprocess.run(
        [
            "patchelf",
            "--force-rpath",
            operation,
            runtime,
            "--add-needed",
            "libstdc++.so.6",
            launcher,
        ],
        check=True,
    )


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["install", "verify"])
    parser.add_argument("host", choices=LOADERS)
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    app = args.app.resolve()
    if args.action == "install":
        if args.host.endswith("-musl"):
            share_llvm(app)
        install("studio", app, args.host, host_files(app), jar_dependencies(args.host))
        configure_launcher(
            app / "jbr/bin/java", "--add-rpath", "$ORIGIN/../../lib/runtime"
        )
        configure_launcher(
            app / "bin/aosstudio", "--set-rpath", "$ORIGIN/../lib/runtime"
        )
    else:
        if args.host.endswith("-musl"):
            for name in SHARED_LLVM:
                if list(app.rglob(name)) != [app / "lib" / name]:
                    raise ValueError(f"Expected one shared copy of {name} in lib/")
        check_elf(app, args.host, host_files(app))
        layoutlib = app / "plugins/design-tools/resources/layoutlib/data/linux/lib64"
        check_elf(app, args.host, elf_files(layoutlib))
