#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
cc -std=c11 -pedantic -Wall -Wextra -Werror -I Sources Sources/AMMetrics.c Tests/metrics.c -lm -o build/metrics
build/metrics
cc -std=c11 -pedantic -Wall -Wextra -Werror -I Sources Sources/AMProcessList.c Tests/processlist.c -o build/processlist
build/processlist
