"""List the notices shipped in the assembled application for its About dialog."""

from argparse import ArgumentParser
from html import escape
from pathlib import Path
import re
from zipfile import ZipFile


def main() -> None:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    app: Path = parser.parse_args().app
    page = app / "license/third-party-libraries.html"
    locations = [
        app / name
        for name in ("license", "jbr/legal", "jbr/Contents/Home/legal", "lib/licenses")
    ]
    locations.extend(
        path
        for name in ("license", "licenses")
        for path in (app / "plugins").rglob(name)
        if path.is_dir()
    )
    documents = {
        path.relative_to(app).as_posix()
        for directory in locations
        for path in directory.rglob("*")
        if path.is_file() and path != page
    }
    embedded_notice = re.compile(
        r"META-INF/(?:LICEN[CS]E|NOTICE|COPYING)(?:[._-][^/]+)?"
        r"|artwork/aosstudio-splash\.(?:LICENSE|NOTICE)"
        r"|LICENSE|icons/seti/LICENSE\.txt",
        re.IGNORECASE,
    )
    for directory in (app / "lib", app / "plugins"):
        for jar in directory.rglob("*.jar"):
            with ZipFile(jar) as archive:
                documents.update(
                    f"{jar.relative_to(app).as_posix()}!/{name}"
                    for name in archive.namelist()
                    if embedded_notice.fullmatch(name)
                )
    if not documents:
        raise ValueError(f"No bundled notices found in {app}")
    page.parent.mkdir(parents=True, exist_ok=True)
    entries = "\n".join(
        f"<li><code>{escape(name)}</code></li>" for name in sorted(documents)
    )
    page.write_text(
        "<html><body>\n"
        "<h1>Bundled licenses and notices</h1>\n"
        "<p>Paths are relative to the AOSStudio installation. "
        "The <code>!/</code> separator marks a file inside a JAR.</p>\n"
        f"<ul>\n{entries}\n</ul>\n"
        "</body></html>\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
