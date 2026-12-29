"""Cache Studio prerequisites, Bazel actions and the shared IDE in branch drafts."""

from argparse import ArgumentParser
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess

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


def cache_name(component: str) -> str:
    # Bazel's Android compiler inputs include the NDK host libraries.
    if component.startswith("android-native-"):
        for line in Path("locks/releases.tsv").read_text().splitlines():
            repo, _, digest, _ = line.split("\t")
            if repo == "ndk":
                return f"studio-{component}-{digest.removeprefix('sha256:')}.tar.zst"
        raise ValueError("Missing build NDK lock")
    return ARCHIVES[component]


def shared_prefix() -> str:
    # Use the checkout's tracked blobs, modes and submodule commits. Every host
    # installs CIDR and Perfetto separately after unpacking the shared tree.
    inputs = subprocess.check_output(
        [
            "git",
            "ls-files",
            "--stage",
            "-z",
            "--",
            "assets",
            "build-common",
            "ci",
            "LICENSE",
            "locks",
            "patches",
            "scripts",
            "sdk",
            ".github/workflows/build*.yml",
            ":(exclude)locks/host-tools.tsv",
            ":(exclude)locks/host-tools-releases.tsv",
        ]
    )
    return f"studio-shared-{sha256(inputs).hexdigest()}-"


def shared_receipt(cache: ReleaseCache, prefix: str) -> Receipt | None:
    release = cache.find()
    if release is None:
        return None
    assets = cache.assets(release)
    for name in assets:
        if name.startswith(prefix) and name.endswith((".tar.zst", ".tar.zst.json")):
            if receipt := cache.lookup(release, name.removesuffix(".json"), assets):
                return receipt
    return None


def main_receipts(repo: str, branch: str) -> dict[str, Receipt]:
    if branch == "main":
        return {}
    cache = ReleaseCache(repo, "main", project="Studio")
    release = cache.find()
    if release is None:
        return {}
    assets = cache.assets(release)
    receipts: dict[str, Receipt] = {}
    for component in ARCHIVES:
        receipt = cache.lookup(release, cache_name(component), assets=assets)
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
    archive = Path("out/dist") / (
        "studio-shared.tar.zst"
        if args.component == "shared"
        else ARCHIVES[args.component]
    )

    manual_build = (
        os.environ.get("GITHUB_ACTIONS") == "true"
        and os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
    )
    if args.component == "shared":
        if args.action == "fetch":
            archive.parent.mkdir(parents=True, exist_ok=True)
            cache.fetch(json.loads(os.environ["STUDIO_SHARED_CACHE"]), archive)
            return
        prefix = shared_prefix()
        shared = shared_receipt(cache, prefix)
        if not shared and branch != "main":
            shared = shared_receipt(
                ReleaseCache(repo, "main", project="Studio"), prefix
            )
        if args.action == "lookup":
            print(f"{'Reuse' if shared else 'Build'} {prefix}*.tar.zst")
            if shared:
                with Path(os.environ["GITHUB_OUTPUT"]).open(
                    "a", encoding="utf-8"
                ) as output:
                    print(
                        f"shared_cache={json.dumps(shared, separators=(',', ':'))}",
                        file=output,
                    )
            return
        if shared:
            return
        # Concurrent cold builds must never clean up each other's partial uploads.
        name = f"{prefix}{os.environ['GITHUB_RUN_ID']}-{os.environ['GITHUB_RUN_ATTEMPT']}.tar.zst"
    else:
        name = cache_name(args.component)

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
