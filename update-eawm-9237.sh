#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9237="$(cat eawm-9237-desc.txt)"

./jira-cli.sh description EAWM-9237 "$DESC_9237"
