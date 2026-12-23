#!/usr/bin/env python3
"""Check the actual app-group entitlement embedded in both Bazel simulator binaries."""

import argparse
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

GROUP = "group.com.stevereitz.poemoftheday"
KEY = "com.apple.security.application-groups"
APP = "Payload/PoemOfTheDay.app"
BINARIES = (
    APP + "/PoemOfTheDay",
    APP + "/PlugIns/PoemOfTheDayWidget.appex/PoemOfTheDayWidget",
)


def entitlement_section(load_commands):
    # The simulator's full iOS entitlements are in __TEXT,__entitlements,
    # distinct from the host macOS ad-hoc codesign entitlements. otool reports
    # the actual Mach-O section's file offset and length.
    pattern = (
        r"(?m)^\s*sectname __entitlements\s*\n"
        r"\s*segname __TEXT\s*\n"
        r"\s*addr 0x[0-9a-fA-F]+\s*\n"
        r"\s*size (0x[0-9a-fA-F]+)\s*\n"
        r"\s*offset ([0-9]+)\s*\n"
    )
    sections = re.findall(pattern, load_commands)
    if len(sections) != 1:
        raise ValueError("Expected one __TEXT,__entitlements section in a thin simulator executable")
    size, offset = sections[0]
    return int(offset), int(size, 16)


def check_ipa(ipa):
    with zipfile.ZipFile(ipa) as archive, tempfile.TemporaryDirectory() as scratch:
        for index, name in enumerate(BINARIES):
            if archive.namelist().count(name) != 1:
                raise ValueError(f"Missing or ambiguous binary: {name}")
            data = archive.read(name)
            binary = Path(scratch) / f"binary-{index}"
            binary.write_bytes(data)
            commands = subprocess.check_output(
                ["xcrun", "otool", "-l", str(binary)], text=True, stderr=subprocess.PIPE
            )
            offset, size = entitlement_section(commands)
            if size <= 0 or size > 1024 * 1024 or offset + size > len(data):
                raise ValueError(f"Invalid simulator entitlement section: {name}")
            entitlements = plistlib.loads(data[offset:offset + size])
            if not isinstance(entitlements, dict) or entitlements.get(KEY) != [GROUP]:
                raise ValueError(f"Missing or unexpected app group in {name}")
            print(f"{name}: {GROUP}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    args = parser.parse_args()
    try:
        check_ipa(args.ipa)
    except (OSError, ValueError, plistlib.InvalidFileException, zipfile.BadZipFile,
            subprocess.CalledProcessError) as exc:
        print(f"App-group check failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
