#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9171="$(cat eawm-9171-desc.txt)"

./jira-cli.sh description EAWM-9171 "$DESC_9171"
