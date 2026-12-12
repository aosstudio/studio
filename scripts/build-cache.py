"""Use a branch draft to cache the Studio host build outputs."""

from argparse import ArgumentParser
import json
import os
from pathlib import Path
import subprocess

from build_common.release_cache import Receipt, ReleaseCache

JBR_INPUTS = (
    "ci/run-debian.sh",
    "ci/setup-debian.sh",
    "locks/inputs.sha256",
    "locks/projects.tsv",
    "locks/ubuntu-downloads.tsv",
    "scripts/cold.sh",
    "scripts/package.sh",
)
INTELLIJ_INPUTS = (
    "assets/intellij-sdk.BUILD.bazel",
    "assets/overrides",
    "locks/releases.tsv",
    ":(glob)locks/studio-*.xml",
    ":(glob)patches/tools-*.patch",
    "scripts/check-graph.sh",
    "scripts/export-platform.sh",
    "scripts/install-sdk.sh",
    "scripts/link-workspace.py",
)


def matches_main(paths: tuple[str, ...]) -> bool:
    result = subprocess.run(
        ["git", "diff", "--quiet", "refs/remotes/origin/main", "HEAD", "--", *paths],
        check=False,
    )
    if result.returncode == 1:
        return False
    result.check_returncode()
    return True


def main_receipts(
    repo: str, branch: str, branch_jbr: Receipt | None
) -> dict[str, Receipt]:
    if branch == "main" or not matches_main(JBR_INPUTS):
        return {}
    cache = ReleaseCache(repo, "main", project="Studio")
    release = cache.find()
    if release is None:
        return {}
    assets = cache.assets(release)
    jbr = cache.lookup(release, "studio-jbr-x86_64-linux-gnu.tar.zst", assets=assets)
    if jbr is None:
        return {}
    # The IntelliJ export used the main JBR. Compare archive parts, since the
    # manifest digest also depends on the asset IDs in its own release.
    if branch_jbr is not None and [part["digest"] for part in branch_jbr["parts"]] != [
        part["digest"] for part in jbr["parts"]
    ]:
        return {}
    receipts = {"jbr": jbr}
    if matches_main(INTELLIJ_INPUTS) and (
        intellij := cache.lookup(
            release, "studio-intellij-x86_64-linux-gnu.tar.zst", assets=assets
        )
    ):
        receipts["intellij"] = intellij
    return receipts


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
    repo = os.environ["GITHUB_REPOSITORY"]
    cache = ReleaseCache(repo, branch, project="Studio")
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
    select_main = args.action == "lookup" and args.component == "jbr"
    fallback: dict[str, Receipt] = (
        main_receipts(repo, branch, receipt)
        if select_main
        else json.loads(os.environ.get("STUDIO_MAIN_CACHE") or "{}")
    )
    draft = cache.tag
    if receipt is None and (receipt := fallback.get(args.component)):
        draft = "main"
    if args.action == "lookup":
        with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
            print(f"hit={'true' if receipt else 'false'}", file=output)
            if select_main:
                print(
                    f"main_cache={json.dumps(fallback, separators=(',', ':'))}",
                    file=output,
                )
        if receipt:
            print(f"Reuse {name} from draft {draft}")
        else:
            print(f"Build {name} for draft {draft}")
    elif receipt is None:
        raise ValueError(f"Missing cache asset {name}")
    else:
        assert archive is not None
        cache.fetch(receipt, archive)


if __name__ == "__main__":
    main()
