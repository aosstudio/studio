import argparse
import json
from pathlib import Path
import re
import shutil
from typing import Any

ALLOWED_LICENSES = {
    "0BSD",
    "Apache-2.0",
    "BSD-2-Clause",
    "BSD-3-Clause",
    "CC0-1.0",
    "ISC",
    "LLVM-exception",
    "MIT",
    "MPL-2.0",
    "Unicode-3.0",
    "Unicode-DFS-2016",
    "Unlicense",
    "Zlib",
}


def install_notices(metadata: Path, destination: Path) -> None:
    graph: dict[str, Any] = json.loads(metadata.read_bytes())
    root: str = graph["resolve"]["root"]
    packages = {package["id"]: package for package in graph["packages"]}
    nodes = {node["id"]: node for node in graph["resolve"]["nodes"]}
    pending = [root]
    seen = {root}
    notices: list[tuple[str, str, Path]] = []
    while pending:
        for edge in nodes[pending.pop()]["deps"]:
            identifier = edge["pkg"]
            if identifier in seen or not any(
                kind["kind"] in (None, "build") for kind in edge["dep_kinds"]
            ):
                continue
            seen.add(identifier)
            pending.append(identifier)
            package = packages[identifier]
            name = package["name"]
            version = package["version"]
            expression = package["license"]
            tokens = set(re.findall(r"[A-Za-z0-9.-]+", expression or ""))
            if not tokens or tokens - ALLOWED_LICENSES - {"AND", "OR", "WITH"}:
                raise ValueError(
                    f"Review the license for {name} {version}: {expression}"
                )
            notices.append(
                (f"{name} {version}", expression, Path(package["manifest_path"]).parent)
            )

    destination.mkdir(exist_ok=True)
    with (destination / "licenses.txt").open(
        "w", encoding="utf-8", newline="\n"
    ) as file:
        for artifact, expression, source in sorted(notices):
            file.write(f"{artifact}: {expression}\n")
            if expression == "MPL-2.0":
                shutil.copytree(
                    source,
                    destination / artifact.replace(" ", "-"),
                    dirs_exist_ok=True,
                    ignore=shutil.ignore_patterns(".cargo-ok"),
                )
                continue
            for notice in source.iterdir():
                if notice.is_file() and notice.name.startswith(
                    ("LICENSE", "COPYRIGHT", "NOTICE")
                ):
                    target = destination / artifact.replace(" ", "-") / notice.name
                    target.parent.mkdir(exist_ok=True)
                    shutil.copyfile(notice, target)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Check and retain Studio launcher notices."
    )
    parser.add_argument("metadata", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    install_notices(args.metadata, args.destination)


if __name__ == "__main__":
    main()
