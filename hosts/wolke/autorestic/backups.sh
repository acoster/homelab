#!/bin/bash
set -euo pipefail

HOMELAB_HOST=wolke
REPO_DIR=${REPO_DIR:-/opt/homelab}
# shellcheck source=common/autorestic/lib.sh
source "${REPO_DIR}/common/autorestic/lib.sh"
homelab_sync "$@"

DOCKER_DATA_DIR=${DOCKER_DATA_DIR:-/var/lib/docker-data}
OUTPUT_DIR=${DOCKER_DATA_DIR}/backups
mkdir -p "${OUTPUT_DIR}"

sqlite_backup "${DOCKER_DATA_DIR}/n8n/database.sqlite" n8n.bak

dpkg --get-selections > "${OUTPUT_DIR}/installed_packages.txt"

run_autorestic --ci backup -a
