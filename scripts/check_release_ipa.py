#!/usr/bin/env python3
"""Read-only preflight for the intended Poetry app and embedded iOS widget."""

import argparse
import plistlib
import re
import sys
import zipfile
from xml.parsers.expat import ExpatError
from pathlib import Path, PurePosixPath

APP_ID = "Stevereitz.Poem-of-the-Day"
WIDGET_ID = APP_ID + ".Poem-of-the-Day-Widget"
MAX_PLIST_BYTES = 1024 * 1024


class PreflightError(Exception):
    pass


def validate_intent(version, build):
    for label, value in (("version", version), ("build", build)):
        if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", value):
            raise PreflightError(f"Expected {label} must contain one to three numeric components")


def read_plist(archive, path):
    matches = [info for info in archive.infolist() if info.filename == path]
    if len(matches) != 1:
        raise PreflightError(f"Expected exactly one {path}")
    info = matches[0]
    if info.file_size > MAX_PLIST_BYTES:
        raise PreflightError(f"Unexpectedly large Info.plist: {path}")
    try:
        result = plistlib.loads(archive.read(info))
    except (plistlib.InvalidFileException, ValueError, OverflowError, ExpatError) as exc:
        raise PreflightError(f"Invalid Info.plist: {path}") from exc
    if not isinstance(result, dict):
        raise PreflightError(f"Info.plist is not a dictionary: {path}")
    return result


def check_bundle(archive, path, expected_id, package_type, version, build):
    metadata = read_plist(archive, path)
    expected = {
        "CFBundleIdentifier": expected_id,
        "CFBundlePackageType": package_type,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "DTPlatformName": "iphoneos",
    }
    for key, value in expected.items():
        if metadata.get(key) != value:
            raise PreflightError(f"{path}: {key} expected {value!r}, got {metadata.get(key)!r}")
    executable = metadata.get("CFBundleExecutable")
    if not isinstance(executable, str) or not executable or executable in {".", ".."} or "/" in executable:
        raise PreflightError(f"{path}: missing or invalid CFBundleExecutable")
    binary = str(PurePosixPath(path).parent / executable)
    matches = [info for info in archive.infolist() if info.filename == binary]
    if len(matches) != 1 or matches[0].file_size == 0:
        raise PreflightError(f"{path}: expected executable is missing or empty")


def check_ipa(ipa, version, build):
    validate_intent(version, build)
    try:
        with zipfile.ZipFile(ipa) as archive:
            names = archive.namelist()
            apps = [name for name in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
            if len(apps) != 1:
                raise PreflightError("Expected exactly one main iOS application Info.plist")
            app = apps[0]
            check_bundle(archive, app, APP_ID, "APPL", version, build)
            root = str(PurePosixPath(app).parent)
            pattern = re.escape(root) + r"/PlugIns/[^/]+\.appex/Info\.plist"
            extensions = [name for name in names if re.fullmatch(pattern, name)]
            # Poetry ships one widget extension. Reject an absent or ambiguous
            # extension rather than silently validating only the app.
            if len(extensions) != 1:
                raise PreflightError("Expected exactly one embedded widget Info.plist")
            check_bundle(archive, extensions[0], WIDGET_ID, "XPC!", version, build)
    except (OSError, zipfile.BadZipFile, RuntimeError) as exc:
        raise PreflightError("Unable to read the IPA as a valid ZIP archive") from exc


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    inputs = commands.add_parser("inputs", help="Validate release intent before signing")
    artifact = commands.add_parser("ipa", help="Validate a built device IPA before upload")
    artifact.add_argument("ipa", type=Path)
    for command in (inputs, artifact):
        command.add_argument("--version", required=True)
        command.add_argument("--build", required=True)
    args = parser.parse_args(argv)
    try:
        if args.command == "inputs":
            validate_intent(args.version, args.build)
            print(f"Release intent: {args.version} ({args.build})")
        else:
            check_ipa(args.ipa, args.version, args.build)
            print(f"Device app and widget metadata match {args.version} ({args.build}).")
    except PreflightError as exc:
        print(f"Release preflight failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
