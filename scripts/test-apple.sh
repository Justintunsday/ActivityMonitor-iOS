#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun --sdk macosx clang -fobjc-arc -fmodules -Wall -Wextra -Wno-unused-parameter \
  -Werror=implicit-function-declaration -I Sources -x objective-c \
  Sources/AMMetrics.c Sources/AMProcessList.c Sources/AMSampler.m Sources/AMJetsam.m Tests/apple.m \
  -framework Foundation -framework CoreFoundation -o build/apple-tests
build/apple-tests
