"""Recreate the public manifest's repository linkfiles in the build tree."""

import argparse
from pathlib import Path
from xml.etree import ElementTree


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("checkout", type=Path)
    args = parser.parse_args()
    for project in ElementTree.parse(args.manifest).getroot().findall("project"):
        source = args.checkout / project.attrib["path"]
        if not source.is_dir():
            continue
        for item in project.findall("linkfile"):
            link = args.checkout / item.attrib["dest"]
            if not item.attrib["src"].startswith("bazel/") or (
                link.name == "WORKSPACE" or link.name.endswith(".darwin")
            ):
                continue
            target = source / item.attrib["src"]
            if not target.is_file():
                raise FileNotFoundError(target)
            link.parent.mkdir(parents=True, exist_ok=True)
            if link.is_symlink() and link.readlink() == target:
                continue
            link.symlink_to(target)


if __name__ == "__main__":
    main()
