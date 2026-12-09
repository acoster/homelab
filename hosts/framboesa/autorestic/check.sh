#!/bin/bash
set -euo pipefail

HOMELAB_HOST=framboesa
REPO_DIR=${REPO_DIR:-/opt/homelab}
# shellcheck source=common/autorestic/lib.sh
source "${REPO_DIR}/common/autorestic/lib.sh"
homelab_sync "$@"

autorestic_check
