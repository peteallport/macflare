#!/usr/bin/env bash
# Created by Peter C. Allport
# Only legacy analyzers use this disposable snapshot of the index.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
scratch="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/macflare-analysis.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
git checkout-index --all --prefix="$scratch/"
cd "$scratch"
project=macflare.xcodeproj
test -f "$project/project.xcproj"
test ! -e "$project/project.pbxproj"
xcodebuild -project "$project" -convert-project pbxproj
test -s "$project/project.pbxproj"
test ! -e "$project/project.xcproj"
case "${1:-}" in
    periphery)
        periphery scan --config .periphery.yml --clean-build -- CODE_SIGNING_ALLOWED=NO \
            -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        ;;
    codeql)
        mkdir "$RUNNER_TEMP/codeql-project"
        python3 -B script/codeql-project.py "$project/project.pbxproj" "$RUNNER_TEMP/codeql-project/project.pbxproj"
        ;;
    *) echo "Expected periphery or codeql." >&2; exit 2 ;;
esac
