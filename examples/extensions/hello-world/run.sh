#!/usr/bin/env bash
set -euo pipefail
name=${1:-Atelier}
printf 'Hello, %s. Extension %s is running on API %s.\n' \
  "$name" "$ATELIER_PLUGIN_ID" "$ATELIER_PLUGIN_API_VERSION"
if [ -n "${ATELIER_ACTIVE_PRESET:-}" ]; then
  printf 'Active preset: %s\n' "$ATELIER_ACTIVE_PRESET"
fi
