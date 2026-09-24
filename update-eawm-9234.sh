#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9234="$(cat eawm-9234-desc.txt)"

./jira-cli.sh description EAWM-9234 "$DESC_9234"
