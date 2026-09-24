#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9268="$(cat eawm-9268-desc.txt)"

./jira-cli.sh description EAWM-9268 "$DESC_9268"
