#!/bin/sh
# Runs the package's tests with coverage: ./test.sh [binx test arguments]
#
# Every line must run (100%). The tests start their own servers on ports
# 27610 to 27616 of this computer.
set -eu
cd "$(dirname "$0")"

binx test --coverage --min 100 "$@"
