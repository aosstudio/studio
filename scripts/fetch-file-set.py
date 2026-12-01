#!/usr/bin/env python3
"""Rebuild a locked input archive from individually verified upstream files."""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
from tempfile import TemporaryDirectory
from time import time_ns
from urllib.parse import urlsplit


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
        decoded = Path(scratch) / "decoded"
        for url in urls:
            parsed = urlsplit(url)
            if parsed.scheme != "https" or not parsed.hostname or parsed.username:
                raise ValueError(f"Invalid upstream HTTPS URL {url}")
            gitiles = parsed.query == "format=TEXT"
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
                    "4" if gitiles else "2",
                    "--retry-max-time",
                    "60",
                    "--max-filesize",
                    str(
                        ((expected_size + 2) // 3 * 4 + 4096)
                        if gitiles
                        else expected_size
                    ),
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
            if gitiles:
                with archive.open("rb") as source, decoded.open("wb") as output:
                    result = subprocess.run(
                        ["base64", "--decode"],
                        stdin=source,
                        stdout=output,
                        stderr=subprocess.PIPE,
                        text=True,
                    )
                if result.returncode:
                    errors.append(f"{url}: {result.stderr.strip()}")
                    continue
            payload = decoded if gitiles else archive
            with payload.open("rb") as source:
                actual = hashlib.file_digest(source, "sha256").hexdigest()
            if payload.stat().st_size != expected_size or actual != digest:
                errors.append(
                    f"{url}: expected {expected_size} bytes and SHA-256 {digest}, got {actual}"
                )
                continue
            payload.chmod(int(mode, 8))
            payload.replace(target)
            return
    raise RuntimeError(f"{name} could not be acquired:\n" + "\n".join(errors))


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
        workers = 4 if group == "workspace" else 12
        with ThreadPoolExecutor(max_workers=workers) as pool:
            downloads = [pool.submit(fetch, entry, stage) for entry in entries]
            errors = []
            for index, future in enumerate(as_completed(downloads), 1):
                try:
                    future.result()
                except (RuntimeError, ValueError, OSError) as error:
                    errors.append(str(error))
                if index % 100 == 0 or index == len(entries):
                    print(
                        f"{group}: {index}/{len(entries)} downloads checked", flush=True
                    )
        if errors:
            raise RuntimeError("\n\n".join(errors))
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
