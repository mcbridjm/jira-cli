#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9217="$(cat eawm-9217-desc.txt)"

./jira-cli.sh description EAWM-9217 "$DESC_9217"
