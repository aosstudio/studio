"""Use a branch draft to cache the Studio host build outputs."""

from argparse import ArgumentParser
import os
from pathlib import Path

from build_common.release_cache import ReleaseCache


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("lookup", "fetch", "store"))
    parser.add_argument("component", choices=("jbr", "intellij"))
    parser.add_argument("archive", nargs="?", type=Path)
    args = parser.parse_args()

    ref = os.environ["GITHUB_REF"]
    if not ref.startswith("refs/heads/"):
        raise ValueError(f"Expected a branch ref: {ref}")
    branch = ref.removeprefix("refs/heads/")
    cache = ReleaseCache(os.environ["GITHUB_REPOSITORY"], branch, project="Studio")
    name = f"studio-{args.component}-x86_64-linux-gnu.tar.zst"
    archive: Path | None = args.archive
    if args.action != "lookup" and archive is None:
        parser.error("fetch and store require an archive path")

    if args.action == "store":
        if (
            os.environ.get("GITHUB_ACTIONS") != "true"
            or os.environ.get("GITHUB_EVENT_NAME") != "workflow_dispatch"
        ):
            raise ValueError("The manual GitHub build stores Studio cache artifacts")
        assert archive is not None
        if archive.name != name or archive.stat().st_size == 0:
            raise ValueError(f"Expected a nonempty {name}")
        cache.store(cache.ensure(), name, archive)
        return

    release = cache.find()
    receipt = cache.lookup(release, name) if release is not None else None
    if args.action == "lookup":
        with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
            print(f"hit={'true' if receipt else 'false'}", file=output)
        print(f"{'Reuse' if receipt else 'Build'} {name} for draft {cache.tag}")
    elif receipt is None:
        raise ValueError(f"Missing cache asset {name}")
    else:
        assert archive is not None
        cache.fetch(receipt, archive)


if __name__ == "__main__":
    main()
