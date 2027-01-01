#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
cc -std=c11 -pedantic -Wall -Wextra -Werror -I Sources Sources/AMMetrics.c Tests/metrics.c -lm -o build/metrics
build/metrics
