#!/usr/bin/env bash

set -euo pipefail

# Root directory to search.
# Default is current directory.
ROOT="${1:-$(pwd)}"

echo "Scanning Flutter projects under:"
echo "  $ROOT"
echo

find "$ROOT" \
    \( \
        -name .git -o \
        -name build -o \
        -name .dart_tool -o \
        -name .idea -o \
        -name .vscode -o \
        -name ios -o \
        -name android -o \
        -name linux -o \
        -name macos -o \
        -name windows -o \
        -name web -o \
        -name test -o \
        -name integration_test -o \
        -name node_modules -o \
        -name .fvm -o \
        -name .pub-cache \
    \) -prune \
    -o \
    -type f -name "pubspec.yaml" -print |
while IFS= read -r pubspec; do

    project_dir="$(dirname "$pubspec")"

    echo "========================================"
    echo "Project: $project_dir"
    echo "========================================"

    (
        cd "$project_dir"

        flutter clean
        flutter pub get
    )

    echo
done

echo "Done."
