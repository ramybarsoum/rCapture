#!/usr/bin/env python3
"""Build an appcast for a single notarized disk image before signing the feed."""
import argparse
import base64
import email.utils
import plistlib
import re
import xml.etree.ElementTree as ET
from pathlib import Path

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ORIGIN = "https://rcapture.rbrain.ai"
ET.register_namespace("sparkle", SPARKLE)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("signature", help="Public archive signature from Sparkle sign_update -p")
    parser.add_argument("feed", type=Path)
    args = parser.parse_args()
    if len(base64.b64decode(args.signature, validate=True)) != 64:
        parser.error("Expected an Ed25519 archive signature")
    with (args.app / "Contents/Info.plist").open("rb") as plist:
        info = plistlib.load(plist)
    version = info["CFBundleShortVersionString"]
    build = info["CFBundleVersion"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not re.fullmatch(r"\d+", build):
        parser.error("Expected a three-part marketing version and a numeric build number")
    if args.archive.name != f"rCapture-{version}-{build}.dmg":
        parser.error("Archive filename must match the version and build in Info.plist")

    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "rCapture Updates"
    ET.SubElement(channel, "link").text = ORIGIN
    ET.SubElement(channel, "description").text = "Signed updates for rCapture."
    ET.SubElement(channel, f"{{{SPARKLE}}}bundleIdentifier").text = info["CFBundleIdentifier"]
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"rCapture {version}"
    ET.SubElement(item, "pubDate").text = email.utils.formatdate(usegmt=True)
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = build
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version
    minimum = info["LSMinimumSystemVersion"].split(".")
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = ".".join((minimum + ["0", "0"])[:3])
    ET.SubElement(item, "enclosure", {
        "url": f"{ORIGIN}/updates/{args.archive.name}",
        f"{{{SPARKLE}}}edSignature": args.signature,
        "length": str(args.archive.stat().st_size),
        "type": "application/octet-stream",
    })
    tree = ET.ElementTree(rss)
    ET.indent(tree, space="  ")
    tree.write(args.feed, encoding="utf-8", xml_declaration=True)


if __name__ == "__main__":
    main()
