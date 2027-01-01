#!/usr/bin/env bash
# The patched upstream sources
set -euo pipefail
"$(cd "$(dirname "$0")/../.." && pwd)/tools/prepare_upstream.sh" >/dev/null
