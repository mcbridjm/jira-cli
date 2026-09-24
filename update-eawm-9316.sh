#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9316="$(cat eawm-9316-desc.txt)"

./jira-cli.sh description EAWM-9316 "$DESC_9316"
