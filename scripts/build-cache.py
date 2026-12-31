"""Cache Studio prerequisites, Bazel actions and the shared IDE in branch drafts."""

from argparse import ArgumentParser
import json
import os
from pathlib import Path

from build_common.release_cache import Receipt, ReleaseCache

ARCHIVES = {
    "jbr": "studio-jbr-x86_64-linux-gnu.tar.zst",
    "intellij": "studio-intellij-x86_64-linux-gnu.tar.zst",
    "native-host": "studio-native-host.tar.zst",
    "android-plugins": "studio-android-plugins.tar.zst",
    **{
        f"android-native-{abi}": f"studio-android-native-{abi}.tar.zst"
        for abi in ("arm64-v8a", "armeabi-v7a", "x86_64", "x86")
    },
}


def main_receipts(repo: str, branch: str) -> dict[str, Receipt]:
    if branch == "main":
        return {}
    cache = ReleaseCache(repo, "main", project="Studio")
    release = cache.find()
    if release is None:
        return {}
    assets = cache.assets(release)
    receipts: dict[str, Receipt] = {}
    for component, name in ARCHIVES.items():
        receipt = cache.lookup(release, name, assets=assets)
        if receipt is not None:
            receipts[component] = receipt
    return receipts


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("lookup", "fetch", "store"))
    parser.add_argument("component", choices=[*ARCHIVES, "shared"])
    args = parser.parse_args()

    ref = os.environ["GITHUB_REF"]
    if not ref.startswith("refs/heads/"):
        raise ValueError(f"Expected a branch ref: {ref}")
    branch = ref.removeprefix("refs/heads/")
    repo = os.environ["GITHUB_REPOSITORY"]
    cache = ReleaseCache(repo, branch, project="Studio")
    name = (
        "studio-shared.tar.zst"
        if args.component == "shared"
        else ARCHIVES[args.component]
    )
    archive = Path("out/dist") / name

    manual_build = (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
    )
    if args.component == "shared" and args.action != "store":
        # Another run may have populated the draft since the planning job.
        planned = os.environ.get("STUDIO_SHARED_CACHE")
        shared: Receipt | None = (
            json.loads(planned) if planned else cache.lookup(cache.find(), name)
        )
        if shared is None and branch != "main":
            main_cache = ReleaseCache(repo, "main", project="Studio")
            shared = main_cache.lookup(main_cache.find(), name)
        if shared is None:
            print(f"Build {name}")
            return
        print(f"Reuse {name}")
        if args.action == "fetch":
            archive.parent.mkdir(parents=True, exist_ok=True)
            cache.fetch(shared, archive)
            # GNU still needs its JBR and the SDK for the GUI checks.
            result = "shared=true"
            if os.environ["PACKAGE_GNU"] != "true":
                result += "\nhit=true"
        else:
            result = f"shared_cache={json.dumps(shared, separators=(',', ':'))}"
        with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
            print(result, file=output)
        return

    if args.action == "store":
        if not manual_build:
            raise ValueError("The manual GitHub build stores Studio cache artifacts")
        if archive.stat().st_size == 0:
            raise ValueError(f"Expected a nonempty {name}")
        cache.store(cache.ensure(), name, archive)
        return

    release = cache.find()
    receipt = cache.lookup(release, name) if release is not None else None
    select_main = args.action == "lookup" and args.component == "jbr"
    fallback: dict[str, Receipt] = (
        main_receipts(repo, branch)
        if select_main
        else json.loads(os.environ.get("STUDIO_MAIN_CACHE") or "{}")
    )
    draft = cache.tag
    if receipt is None and (receipt := fallback.get(args.component)):
        draft = "main"
    if args.action == "lookup":
        # Create a missing branch draft once, before parallel ABI jobs can write.
        if (
            manual_build
            and select_main
            and release is None
            and len(fallback) < len(ARCHIVES)
        ):
            cache.ensure()
        with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
            print(f"hit={'true' if receipt else 'false'}", file=output)
            print(f"archive={archive}", file=output)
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
        cache.fetch(receipt, archive)


if __name__ == "__main__":
    main()
