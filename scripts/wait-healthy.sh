#!/usr/bin/env bash
# Waits until the preview is healthy and runs the expected commit.
# Usage: wait-healthy.sh URL SHA [TIMEOUT_SECONDS]
set -euo pipefail

url=$1 sha=$2 timeout=${3:-300}
deadline=$((SECONDS + timeout))

while ((SECONDS < deadline)); do
  if body=$(curl --silent --fail --max-time 10 "$url/healthz") &&
    [[ $(jq -r '.commit' <<<"$body" 2>/dev/null) == "$sha" ]]; then
    echo "Healthy at commit $sha."
    exit 0
  fi
  sleep "${POLL_SECONDS:-5}"
done

echo "::error::$url did not become healthy at commit $sha within $timeout seconds."
exit 1
