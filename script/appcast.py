"""Generate and sign the single-release feed after the final DMG is assembled."""
import os
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
SIGN = ROOT / ".build/artifacts/sparkle/Sparkle/bin/sign_update"


def sign(*args):
    env = os.environ.copy()
    key = env.pop("SPARKLE_PRIVATE_KEY", "").strip()
    if not key:
        raise SystemExit("Missing SPARKLE_PRIVATE_KEY")
    return subprocess.run([SIGN, "--ed-key-file", "-", *args], input=key + "\n",
                          text=True, stdout=subprocess.PIPE, check=True, env=env).stdout.strip()


def publish(dmg, notes, url, bundle_id="com.gdaniil.safari3000"):
    match = re.fullmatch(r"safari3000-(\d+\.\d+\.\d+)\.dmg", dmg.name)
    if not match:
        raise SystemExit("Expected safari3000-X.Y.Z.dmg")
    version = match[1]
    signature = sign("-p", dmg)
    sign("--verify", dmg, signature)
    rss = ET.Element("rss", {"version": "2.0", "xmlns:sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "safari3000"
    ET.SubElement(channel, "sparkle:bundleIdentifier").text = bundle_id
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"safari3000 {version}"
    ET.SubElement(item, "sparkle:version").text = version
    ET.SubElement(item, "sparkle:shortVersionString").text = version
    ET.SubElement(item, "sparkle:minimumSystemVersion").text = "14.0"
    ET.SubElement(item, "description", {"sparkle:descriptionFormat": "plain-text"}).text = notes
    ET.SubElement(item, "enclosure", {"url": url, "type": "application/octet-stream",
                                     "length": str(dmg.stat().st_size), "sparkle:edSignature": signature})
    feed = dmg.with_name("appcast.xml")
    ET.indent(rss)
    ET.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
    sign(feed)
    sign("--verify", feed)
    ET.parse(feed)


if __name__ == "__main__":
    archive = Path(sys.argv[1])
    release = sys.argv[2]
    if archive.name != f"safari3000-{release}.dmg":
        raise SystemExit("DMG version must match the release tag")
    publish(archive, Path(sys.argv[3]).read_text(encoding="utf-8").strip(),
            f"https://github.com/gdaniil/safari3000/releases/download/v{release}/{archive.name}")
