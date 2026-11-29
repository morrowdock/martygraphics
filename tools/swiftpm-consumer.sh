#!/usr/bin/env bash
set -euo pipefail

revision=${MARTYGRAPHICS_REVISION:?Set MARTYGRAPHICS_REVISION to a full commit SHA}
[[ $revision =~ ^[[:xdigit:]]{40}$ ]]
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch/Sources/Consumer"
cat > "$scratch/Package.swift" <<'MANIFEST'
// swift-tools-version: 6.0
import Foundation
import PackageDescription

let url = ProcessInfo.processInfo.environment["MARTYGRAPHICS_URL"]
    ?? "https://github.com/morrowdock/martygraphics"
let revision = ProcessInfo.processInfo.environment["MARTYGRAPHICS_REVISION"]!
let package = Package(
    name: "Consumer",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "martygraphics", url: url, revision: revision)],
    targets: [.executableTarget(name: "Consumer", dependencies: [
        .product(name: "MartyGraphics", package: "martygraphics")
    ])]
)
MANIFEST
cat > "$scratch/Sources/Consumer/main.swift" <<'SWIFT'
import Foundation
import MartyGraphics

if case .success = MGParser.scene(data: Data()) {
    fatalError("An empty scene must be refused")
}
SWIFT
swift run --package-path "$scratch" --jobs 2 Consumer
