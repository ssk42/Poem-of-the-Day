#!/usr/bin/env bash
# Run real Foundation-only news ingestion and mood-analysis fixtures without an iOS SDK.
# The native Xcode/Bazel test targets also discover NewsIngestionTests.swift.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/poetry-news.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/Sources/Poem_of_the_Day" "$scratch/Tests/NewsTests" "$scratch/cache" "$scratch/config" "$scratch/security"
for file in \
    "Core/AppConfiguration.swift" \
    "Core/NewsServiceProtocol.swift" \
    "Models/NewsModels.swift" \
    "Models/VibeModels.swift" \
    "Services/VibeTextAnalyzer.swift" \
    "Services/NewsService.swift"; do
    cp "$root/Poem of the Day/$file" "$scratch/Sources/Poem_of_the_Day/"
done
cp "$root/PoemOfTheDayTests/Services/NewsIngestionTests.swift" "$scratch/Tests/NewsTests/"
cp "$root/PoemOfTheDayTests/Core/VibeTextAnalyzerTests.swift" "$scratch/Tests/NewsTests/"
cp "$root/Poem of the Day/Services/VibeKeywords.json" "$scratch/Tests/NewsTests/"
cat > "$scratch/Package.swift" <<'MANIFEST'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PoetryNews",
    targets: [
        .target(name: "Poem_of_the_Day"),
        .testTarget(name: "NewsTests", dependencies: ["Poem_of_the_Day"], resources: [.copy("VibeKeywords.json")])
    ]
)
MANIFEST
CLANG_MODULE_CACHE_PATH="$scratch/cache/clang" "${SWIFT:-swift}" test \
    --package-path "$scratch" \
    --cache-path "$scratch/cache" \
    --config-path "$scratch/config" \
    --security-path "$scratch/security" \
    "$@"
