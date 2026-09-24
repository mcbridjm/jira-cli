#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DESC_9227="$(cat eawm-9227-desc.txt)"

./jira-cli.sh description EAWM-9227 "$DESC_9227"
