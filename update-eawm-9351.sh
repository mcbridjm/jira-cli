#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9351="$(cat eawm-9351-desc.txt)"

./jira-cli.sh description EAWM-9351 "$DESC_9351"
