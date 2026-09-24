#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9315="$(cat eawm-9315-desc.txt)"

./jira-cli.sh description EAWM-9315 "$DESC_9315"
