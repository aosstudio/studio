"""Register the installed AOSStudio SDK in an isolated verification profile."""

from pathlib import Path
import sys
from xml.etree.ElementTree import Element, ElementTree, SubElement


def register(config: Path, sdk: Path) -> None:
    platform = sdk / "platforms/android-37.0"
    framework = platform / "android.jar"
    if not framework.is_file():
        raise FileNotFoundError(framework)
    application = Element("application")
    component = SubElement(application, "component", name="ProjectJdkTable")
    entry = SubElement(component, "jdk", version="2")
    SubElement(entry, "name", value="AOSStudio Android API 37.0")
    SubElement(entry, "type", value="Android SDK")
    SubElement(entry, "homePath", value=str(sdk))
    roots = SubElement(entry, "roots")
    for kind in ("annotationsPath", "classPath", "javadocPath", "sourcePath"):
        root = SubElement(SubElement(roots, kind), "root", type="composite")
        if kind == "classPath":
            SubElement(root, "root", type="simple", url=f"jar://{framework}!/")
    SubElement(entry, "additional", sdk="android-37.0")
    destination = config / "options/jdk.table.xml"
    destination.parent.mkdir(parents=True, exist_ok=True)
    ElementTree(application).write(destination, encoding="utf-8")


if __name__ == "__main__":
    register(Path(sys.argv[1]), Path(sys.argv[2]))
