#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9352="$(cat eawm-9352-desc.txt)"
DESC_9189="$(cat eawm-9189-desc.txt)"

./jira-cli.sh description EAWM-9352 "$DESC_9352"
./jira-cli.sh description EAWM-9189 "$DESC_9189"
