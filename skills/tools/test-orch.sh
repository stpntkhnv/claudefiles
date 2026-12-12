#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
for t in test_orch_files test_orch_lock test_orch test_orch_accept; do
  if [ -f "$here/$t.py" ]; then python3 "$here/$t.py"; fi
done
echo "PASS test-orch"
