#!/usr/bin/env bash
# Run every tests/*_test.lua with plain Lua from the repo root.
# Usage: tests/run_all.sh   (LUA=lua5.4 tests/run_all.sh to pick the binary)
set -u
cd "$(dirname "$0")/.." || exit 1
LUA="${LUA:-lua}"
fail=0
for f in tests/*_test.lua; do
    if ! "$LUA" "$f"; then
        echo "FAIL: $f" >&2
        fail=1
    fi
done
if [ "$fail" -ne 0 ]; then
    echo "some tests failed" >&2
    exit 1
fi
echo "all tests passed"
