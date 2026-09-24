#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9132="$(cat eawm-9132-desc.txt)"

./jira-cli.sh description EAWM-9132 "$DESC_9132"
