#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift test --package-path packages/AdaptiveAI
python3 eval/check_dataset.py
