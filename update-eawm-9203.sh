#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9203="$(cat eawm-9203-desc.txt)"

./jira-cli.sh description EAWM-9203 "$DESC_9203"
