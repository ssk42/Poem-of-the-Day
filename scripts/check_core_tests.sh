#!/bin/bash
# Run a portable subset of the actual XCTest files without an iOS runtime.
# This is deliberately not a replacement for the app/widget/UI iOS test gate.
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    echo "Core checks require macOS with an Apple SDK (SwiftUI and FoundationModels)." >&2
    exit 2
fi
if (( $# > 1 )); then
    echo "Usage: $0 [XCTest name filter]" >&2
    exit 2
fi
filter="${1:-}"
sdk=$(xcrun --sdk macosx --show-sdk-version)
major=${sdk%%.*}
if ! [[ "$major" =~ ^[0-9]+$ ]] || (( major < 26 )); then
    echo "Xcode with the macOS 26+ SDK is required; set DEVELOPER_DIR if needed." >&2
    exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd -P)"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/poetry-core-tests.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch/package/Sources/Poem_of_the_Day" \
    "$scratch/package/Tests/PoemCoreTests" "$scratch/home" "$scratch/tmp"

cat > "$scratch/package/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "PoetryCorePortableRegression",
    platforms: [.macOS("26.0")],
    products: [.library(name: "Poem_of_the_Day", targets: ["Poem_of_the_Day"])],
    targets: [
        .target(name: "Poem_of_the_Day"),
        .testTarget(name: "PoemCoreTests", dependencies: ["Poem_of_the_Day"])
    ],
    swiftLanguageVersions: [.v5]
)
SWIFT

# Explicit allowlist: exclude app startup, UIKit review prompts, app-group
# default clients, UI tests and device-dependent tests. The files below are
# copied verbatim, and repository tests inject synthetic dependencies/storage.
sources=(
    Core/AppConfiguration.swift Core/Protocols.swift Core/SharedModels.swift Core/StorageKeys.swift Core/PoetryDBResponse.swift
    Models/Poem.swift Models/PoemError.swift Models/PoemHistory.swift Models/VibeModels.swift
    Utilities/Logger.swift
    Services/PoemRepository.swift Services/NetworkService.swift Services/NewsService.swift
    Services/VibeAnalyzer.swift Services/AIVibeAnalyzer.swift Services/AIPoemGenerator.swift
    Services/PoemGenerationService.swift Services/LocalPoemGenerator.swift Services/TelemetryService.swift
)
tests=(
    Repositories/PoemRepositoryConcurrencyTests.swift Repositories/PoemRepositoryTests.swift
    Mocks/MockServices.swift TestData/TestData.swift
    Models/PoemTests.swift Models/PoemErrorTests.swift Models/PoemHistoryEntryTests.swift
    Services/NetworkServiceTests.swift Services/NewsServiceTests.swift Services/PoetryDBNetworkTests.swift
    History/PoemHistoryServiceTests.swift
)
for f in "${sources[@]}"; do
    cp "$root/Poem of the Day/$f" "$scratch/package/Sources/Poem_of_the_Day/${f##*/}"
done
for f in "${tests[@]}"; do
    cp "$root/PoemOfTheDayTests/$f" "$scratch/package/Tests/PoemCoreTests/${f##*/}"
done

# Do not inherit API keys, test flags or the personal preferences directory.
# There are no SwiftPM package dependencies to fetch.
environment=(
    "HOME=$scratch/home" "CFFIXED_USER_HOME=$scratch/home"
    "TMPDIR=$scratch/tmp" "PATH=$PATH" "LANG=${LANG:-en_US.UTF-8}"
)
if [[ -n "${DEVELOPER_DIR:-}" ]]; then
    environment+=("DEVELOPER_DIR=$DEVELOPER_DIR")
fi
args=(test --package-path "$scratch/package" --scratch-path "$scratch/build" --jobs 4)
if [[ -n "$filter" ]]; then
    args+=(--filter "$filter")
fi
env -i "${environment[@]}" swift "${args[@]}"
