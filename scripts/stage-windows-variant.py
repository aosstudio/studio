import argparse
from hashlib import file_digest
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import host_tools


def windows_vm_option(option: str) -> str:
    for name in ("IDE_HOME", "USER_HOME", "IDE_CACHE_DIR"):
        option = option.replace(f"${name}", f"%{name}%")
    return option.replace(
        "java.desktop/sun.awt.X11=", "java.desktop/sun.awt.windows="
    ).replace(
        "java.desktop/com.sun.java.swing.plaf.gtk=",
        "java.desktop/com.sun.java.swing.plaf.windows=",
    )


def extract_native(archive: Path, members: dict[str, Path]) -> None:
    with ZipFile(archive) as bundle:
        for name, output in members.items():
            output.parent.mkdir(parents=True, exist_ok=True)
            with bundle.open(name) as source, output.open("xb") as destination:
                shutil.copyfileobj(source, destination)


def install_layoutlib(inputs: Path, app: Path, arm64: bool) -> None:
    design = app / "plugins/design-tools"
    data = design / "resources/layoutlib/data"
    native = data / "win/lib64"
    native.mkdir(parents=True, exist_ok=True)
    destinations = {
        "layoutlib_jni.dll": native / "layoutlib_jni.dll",
        "libandroid_runtime.dll": native / "libandroid_runtime.dll",
        "layoutlib_jni.dll.txt": design / "licenses/layoutlib_jni.dll.txt",
        "libandroid_runtime.dll.txt": design / "licenses/libandroid_runtime.dll.txt",
    }
    if arm64:
        for name, output in destinations.items():
            shutil.copy2(inputs / "layoutlib-windows-arm64" / name, output)
        return
    destinations["layoutlib-17.0.4.jar"] = design / "lib/layoutlib.jar"
    lock = Path(__file__).resolve().parents[1] / "locks/windows-layoutlib.sha256"
    digests = {
        path: digest
        for digest, path in (line.split() for line in lock.read_text().splitlines())
    }
    for name, output in destinations.items():
        relative = f"layoutlib-windows/{name}"
        source = inputs / relative
        with source.open("rb") as stream:
            actual = file_digest(stream, "sha256").hexdigest()
        if actual != digests[relative]:
            raise ValueError(f"SHA-256 mismatch for {source}")
        shutil.copy2(source, output)
    (app / "GainMap-NOTICE.txt").write_bytes(
        b"This product includes Gain Map technology under license by Adobe.\n\n"
        b"Adobe Gain Map Specification Patent License:\n"
        b"https://helpx.adobe.com/si/camera-raw/desktop/hdr-and-advanced-output/"
        b"gain-map.html#gain-map-specification-patent-license\n\n"
        b"The Layoutlib Windows runtime's component notices are included in\n"
        b"plugins/design-tools/licenses/libandroid_runtime.dll.txt and layoutlib_jni.dll.txt.\n"
    )


def stage(
    target: str,
    shared: Path,
    native: Path,
    maven: Path,
    inputs: Path,
    jbr: Path,
    app: Path,
) -> None:
    arm64 = target == "aarch64-windows"
    java_arch = "aarch64" if arm64 else "amd64"
    pty_arch = "aarch64" if arm64 else "x86-64"
    sqlite_arch = "aarch64" if arm64 else "x86_64"
    skiko_arch = "arm64" if arm64 else "x64"
    media_arch = "arm64" if arm64 else "x86_64"
    shutil.copytree(shared, app)
    shutil.copytree(jbr, app / "jbr", ignore=shutil.ignore_patterns("src.zip", "*.pdb"))

    for path in (
        "bin/aosstudio",
        "bin/fsnotifier",
        "bin/aosstudio-boot-jars.txt",
        "bin/aosstudio-jvm-args.txt",
        "bin/product-info.json",
        "lib/jna/amd64/libjnidispatch.so",
        "lib/jetbrains.intellij.deps.java.atk.wrapper.linux.jar",
        "lib/skiko-awt-runtime-all/libskiko-linux-x64.so",
        "plugins/android/resources/native/libimage_converter.so",
        "plugins/android/resources/native/libjni_object_tagger.so",
        "plugins/android/lib/ffmpeg-7.1.1-1.5.12-linux-x86_64.jar",
        "plugins/android/lib/javacpp-1.5.12-linux-x86_64.jar",
    ):
        (app / path).unlink()
    for path in (
        "lib/pty4j/linux",
        "lib/native/linux-x86_64",
        "plugins/design-tools/resources/layoutlib/data/linux",
    ):
        shutil.rmtree(app / path)
    for name in ("layoutlib_jni.so.txt", "libandroid_runtime.so.txt"):
        (app / "plugins/design-tools/licenses" / name).unlink(missing_ok=True)

    for binary, destination in (
        ("aosstudio.exe", "bin/aosstudio.exe"),
        ("libunwind.dll", "bin/libunwind.dll"),
        ("fsnotifier-msvc/fsnotifier.exe", "bin/fsnotifier.exe"),
        ("image_converter.dll", "plugins/android/resources/native/image_converter.dll"),
        (
            "jni_object_tagger.dll",
            "plugins/android/resources/native/jni_object_tagger.dll",
        ),
    ):
        shutil.copy2(native / binary, app / destination)

    extract_native(
        maven / "jna-5.17.0.jar",
        {
            f"com/sun/jna/win32-{pty_arch}/jnidispatch.dll": app
            / f"lib/jna/{java_arch}/jnidispatch.dll"
        },
    )
    extract_native(
        maven / "native-3.42.0-jb.1.jar",
        {
            f"sqlite/win-{sqlite_arch}/sqliteij.dll": app
            / f"lib/native/win-{sqlite_arch}/sqliteij.dll"
        },
    )
    extract_native(
        maven / "skiko-awt-runtime-all-0.150.1.jar",
        {
            name: app / "lib/skiko-awt-runtime-all" / name
            for name in (
                f"skiko-windows-{skiko_arch}.dll",
                f"skiko-windows-{skiko_arch}.dll.sha256",
                "icudtl.dat",
            )
        },
    )
    pty_directory = f"win/{pty_arch}"
    extract_native(
        maven / "pty4j-0.13.12.jar",
        {
            f"resources/com/pty4j/native/{pty_directory}/{name}": app
            / "lib/pty4j"
            / pty_directory
            / name
            for name in (
                "conpty.dll",
                "winpty.dll",
                "winpty-agent.exe",
                "OpenConsole.exe",
                "win-helper.dll",
            )
        },
    )
    android = app / "plugins/android"
    for name in (
        f"ffmpeg-7.1.1-1.5.12-windows-{media_arch}.jar",
        f"javacpp-1.5.12-windows-{media_arch}.jar",
    ):
        shutil.copy2(native / "jars" / name, android / "lib" / name)
    for name in (
        "ffmpeg-LICENSE.LGPLv3",
        "javacpp-LICENSE.txt",
        "libaom-LICENSE",
        "libaom-PATENTS",
    ):
        shutil.copy2(native / "notices" / name, android / "licenses" / name)
    licenses = app / "lib/licenses"
    licenses.mkdir(parents=True, exist_ok=True)
    shutil.copy2(native / "libunwind-LICENSE.txt", licenses / "libunwind-LICENSE.txt")
    shutil.copytree(native / "launcher-notices", licenses / "xplat-launcher")
    install_layoutlib(inputs, app, arm64)
    host_tools.install(target, inputs, app)
    if arm64:
        # The CRT bundle includes an ARM64EC DLL for x64 callers. Native
        # ARM64 LLDB and Python import vcruntime140.dll instead.
        (app / "plugins/android-ndk/resources/lldb/bin/vcruntime140_1.dll").unlink()

    product = json.loads((app / "product-info.json").read_bytes())
    (launcher,) = product["launch"]
    launcher["os"] = "Windows"
    launcher["arch"] = java_arch
    launcher["launcherPath"] = "bin/aosstudio.exe"
    launcher["javaExecutablePath"] = "jbr/bin/java.exe"
    launcher["bootClassPathJarNames"] = [
        name
        for name in launcher["bootClassPathJarNames"]
        if name != "jetbrains.intellij.deps.java.atk.wrapper.linux.jar"
    ]
    launcher["additionalJvmArguments"] = [
        f"-Djna.boot.library.path=%IDE_HOME%/lib/jna/{java_arch}"
        if arg.startswith("-Djna.boot.library.path=")
        else windows_vm_option(arg)
        for arg in launcher["additionalJvmArguments"]
    ] + ["-Ddisable.android.first.run=true", "-Dgradle.ide.agp.version.to.use=9.5.2"]
    vm_options = app / launcher["vmOptionsFilePath"]
    vm_options.write_bytes(
        windows_vm_option(vm_options.read_text(encoding="utf-8")).encode("utf-8")
    )
    payload = (json.dumps(product, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    (app / "product-info.json").write_bytes(payload)
    subprocess.run(
        [sys.executable, Path(__file__).with_name("write-about-notices.py"), app],
        check=True,
    )


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Assemble a Windows Studio candidate from the shared IDE."
    )
    parser.add_argument("target", choices=("x86_64-windows", "aarch64-windows"))
    parser.add_argument("shared", type=Path)
    parser.add_argument("native", type=Path)
    parser.add_argument("maven", type=Path, help="Directory of locked Maven JARs")
    parser.add_argument("inputs", type=Path, help="Windows Layoutlib inputs")
    parser.add_argument("jbr", type=Path)
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    with TemporaryDirectory(
        prefix=".aosstudio-windows-", dir=args.app.parent
    ) as directory:
        candidate = Path(directory) / args.app.name
        stage(
            args.target,
            args.shared,
            args.native,
            args.maven,
            args.inputs,
            args.jbr,
            candidate,
        )
        candidate.rename(args.app)


if __name__ == "__main__":
    main()
