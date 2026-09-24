#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9404="$(cat eawm-9404-desc.txt)"

./jira-cli.sh description EAWM-9404 "$DESC_9404"
