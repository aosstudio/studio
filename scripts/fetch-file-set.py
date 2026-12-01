#!/usr/bin/env python3
"""Rebuild a locked input archive from individually verified upstream files."""

import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
from tempfile import TemporaryDirectory
from time import time_ns
from urllib.parse import urlsplit


def matches(path: Path, digest: str, size: int) -> bool:
    if path.stat().st_size != size:
        return False
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest() == digest


def fetch(line: str, stage: Path) -> None:
    digest, size, mode, name, *urls = line.split("\t")
    path = PurePosixPath(name)
    if (
        not re.fullmatch(r"[0-9a-f]{64}", digest)
        or mode not in {"644", "755"}
        or str(path) != name
        or path.is_absolute()
        or not path.parts
        or ".." in path.parts
        or not urls
    ):
        raise ValueError(f"Invalid input lock entry for {name}")
    expected_size = int(size)
    target = stage / path
    target.parent.mkdir(parents=True, exist_ok=True)
    errors = []
    with TemporaryDirectory(dir=stage.parent) as scratch:
        archive = Path(scratch) / "download"
        for url in urls:
            parsed = urlsplit(url)
            if parsed.scheme != "https" or not parsed.hostname or parsed.username:
                raise ValueError(f"Invalid upstream HTTPS URL {url}")
            if parsed.hostname == "github.com" and "/releases/download/" in parsed.path:
                # GitHub redirects release downloads to short-lived signed URLs.
                query = f"{parsed.query}&" if parsed.query else ""
                url = parsed._replace(query=f"{query}nonce={time_ns()}").geturl()
            result = subprocess.run(
                [
                    "curl",
                    "--fail",
                    "--silent",
                    "--show-error",
                    "--location",
                    "--proto",
                    "=https",
                    "--proto-redir",
                    "=https",
                    "--connect-timeout",
                    "15",
                    "--speed-limit",
                    "1024",
                    "--speed-time",
                    "30",
                    "--retry",
                    "2",
                    "--retry-max-time",
                    "60",
                    "--max-filesize",
                    str(expected_size),
                    "--output",
                    archive,
                    "--",
                    url,
                ],
                capture_output=True,
                text=True,
            )
            if result.returncode:
                errors.append(f"{url}: {result.stderr.strip()}")
                continue
            if not matches(archive, digest, expected_size):
                errors.append(
                    f"{url}: expected {expected_size} bytes and SHA-256 {digest}"
                )
                continue
            archive.chmod(int(mode, 8))
            archive.replace(target)
            return
    raise RuntimeError(f"{name} could not be acquired:\n" + "\n".join(errors))


def fetch_workspace(entries: list[str], stage: Path) -> None:
    projects: dict[tuple[str, str], list[tuple[str, int, int, str, str]]] = defaultdict(
        list
    )
    for line in entries:
        digest, size_text, mode_text, name, url = line.split("\t")
        match = re.fullmatch(
            r"(https://android\.googlesource\.com/platform/(prebuilts/(?:tools|studio/jdk)))/\+/([0-9a-f]{40})/(.+)\?format=TEXT",
            url,
        )
        if (
            not match
            or name != f"{match[2]}/{match[4]}"
            or ".." in PurePosixPath(name).parts
        ):
            raise ValueError(f"Invalid workspace origin for {name}")
        projects[match[1], match[3]].append(
            (digest, int(size_text), int(mode_text, 8), name, match[4])
        )

    env = {
        **os.environ,
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_TERMINAL_PROMPT": "0",
    }
    for (origin, revision), files in projects.items():
        with TemporaryDirectory(dir=stage.parent) as repository:
            subprocess.run(
                ["git", "init", "--bare", "--quiet", repository], check=True, env=env
            )
            git = [
                "git",
                "-C",
                repository,
                "-c",
                "protocol.allow=never",
                "-c",
                "protocol.https.allow=always",
            ]
            fetch_command = [
                *git,
                "fetch",
                "--quiet",
                "--no-tags",
                "--no-write-fetch-head",
            ]
            subprocess.run(
                [*fetch_command, "--depth=1", "--filter=blob:none", origin, revision],
                check=True,
                env=env,
            )
            tree = subprocess.check_output(
                [*git, "ls-tree", "-rz", revision], text=True, env=env
            )
            blobs = {}
            for entry in tree.rstrip("\0").split("\0"):
                metadata, path = entry.split("\t", 1)
                _, kind, object_id = metadata.split()
                if kind == "blob":
                    blobs[path] = object_id
            selected = sorted({blobs[path] for _, _, _, _, path in files})
            subprocess.run(
                [*fetch_command, "--stdin", origin],
                input="\n".join(selected) + "\n",
                text=True,
                check=True,
                env=env,
            )
            for digest, size, mode, name, path in files:
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                with target.open("wb") as output:
                    subprocess.run(
                        [*git, "cat-file", "blob", blobs[path]],
                        stdout=output,
                        check=True,
                        env=env,
                    )
                if not matches(target, digest, size):
                    raise RuntimeError(
                        f"{name}: expected {size} bytes and SHA-256 {digest}"
                    )
                target.chmod(mode)
            print(
                f"{origin}@{revision}: {len(files)} workspace files checked", flush=True
            )


def fetch_files(group: str, entries: list[str], stage: Path) -> None:
    with ThreadPoolExecutor(max_workers=12) as pool:
        downloads = [pool.submit(fetch, entry, stage) for entry in entries]
        errors = []
        for index, future in enumerate(as_completed(downloads), 1):
            try:
                future.result()
            except (RuntimeError, ValueError, OSError) as error:
                errors.append(str(error))
            if index % 100 == 0 or index == len(entries):
                print(f"{group}: {index}/{len(entries)} downloads checked", flush=True)
    if errors:
        raise RuntimeError("\n\n".join(errors))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "group", choices=["maven", "toolchains", "workspace", "overrides"]
    )
    parser.add_argument("input", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    group: str = args.group
    destination: Path = args.input.resolve() / group
    destination.mkdir(parents=True, exist_ok=True)
    entries = (root / f"locks/{group}-files.tsv").read_text().splitlines()
    paths = [line.split("\t")[3] for line in entries]
    if not entries or len(set(paths)) != len(paths):
        raise ValueError(f"Missing or repeated paths in {group} lock")
    with TemporaryDirectory(dir=destination) as scratch:
        stage = Path(scratch) / "tree"
        stage.mkdir()
        if group == "workspace":
            fetch_workspace(entries, stage)
        else:
            fetch_files(group, entries, stage)
        archive = Path(scratch) / f"{group}.tar"
        subprocess.run(
            [
                "tar",
                "--format=gnu",
                "--sort=name",
                "--mtime=@0",
                "--owner=0",
                "--group=0",
                "--numeric-owner",
                "--mode=go=rX,u+rwX",
                "-C",
                stage,
                "-cf",
                archive,
                ".",
            ],
            check=True,
            env={**os.environ, "LC_ALL": "C"},
        )
        archive.replace(destination / archive.name)


if __name__ == "__main__":
    main()
