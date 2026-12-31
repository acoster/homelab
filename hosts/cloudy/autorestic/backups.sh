#!/bin/bash
set -euo pipefail

HOMELAB_HOST=cloudy
REPO_DIR=${REPO_DIR:-/opt/homelab}
# shellcheck source=common/autorestic/lib.sh
source "${REPO_DIR}/common/autorestic/lib.sh"
homelab_sync "$@"

DOCKER_DATA_DIR=${DOCKER_DATA_DIR:-/var/lib/docker-data}
OUTPUT_DIR=${DOCKER_DATA_DIR}/backups

sqlite_backup "${DOCKER_DATA_DIR}/gotosocial/storage/sqlite.db" gotosocial.bak
sqlite_backup "${DOCKER_DATA_DIR}/monica/storage/database.sqlite" monica.bak

dpkg --get-selections > "${OUTPUT_DIR}/installed_packages.txt"

run_autorestic --ci backup -a
