#!/bin/bash
# Runs the TidyCore tests. Every scan and delete test works in a throwaway
# folder under the temp directory, never in your real home folder.
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --arch arm64 "$@"
