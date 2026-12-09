#!/bin/bash
set -euo pipefail

HOMELAB_HOST=datengrab
REPO_DIR=${REPO_DIR:-/opt/homelab}
PATH=$PATH:/var/services/homes/coster/bin # sops and sqlite3 on the Synology
# shellcheck source=common/autorestic/lib.sh
source "${REPO_DIR}/common/autorestic/lib.sh"
homelab_sync "$@"

autorestic_check
