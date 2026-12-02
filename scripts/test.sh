#!/bin/sh
# Runs `swift test`, retrying only when the Command Line Tools' TestingMacros plugin fails to load
# (a known flake after incremental builds; see CLAUDE.md). Real test failures are never retried.
#
#   scripts/test.sh            all tests
#   scripts/test.sh --filter X passes arguments through to swift test
set -u
cd "$(dirname "$0")/.." || exit 1

log=$(mktemp -t chirkut-test)
trap 'rm -f "$log"' EXIT

attempt=1
while [ "$attempt" -le 4 ]; do
    swift test "$@" >"$log" 2>&1
    status=$?
    if grep -q "Test run with" "$log" || ! grep -q "plugin for module 'TestingMacros' not found" "$log"; then
        break
    fi
    echo "TestingMacros plugin failed to load (attempt $attempt); retrying" >&2
    attempt=$((attempt + 1))
done

# Summary lines and failures only; the full log is noisy.
sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "Test run with|✘ Test .*(failed|recorded)|: error:|error: Build" \
    | grep -v "TestingMacros" | sort -u
exit "$status"
