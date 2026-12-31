#!/bin/bash
set -euo pipefail

HOMELAB_HOST=framboesa
REPO_DIR=${REPO_DIR:-/opt/homelab}
# shellcheck source=common/autorestic/lib.sh
source "${REPO_DIR}/common/autorestic/lib.sh"
homelab_sync "$@"

DOCKER_DATA_DIR=${DOCKER_DATA_DIR:-/var/lib/docker-data}
OUTPUT_DIR=${DOCKER_DATA_DIR}/backups

curl -fsS -m 60 -X POST http://127.0.0.1:8000/api/v1/backup > /dev/null \
  || echo "WARNING: spoolman backup API call failed" >&2
docker exec netbox-db pg_dump -U netbox netbox > "${OUTPUT_DIR}/netbox.sql"
docker exec shlink-db pg_dump -U shlink shlink > "${OUTPUT_DIR}/shlink.sql"
dpkg --get-selections > "${OUTPUT_DIR}/installed_packages.txt"

sqlite_backup "${DOCKER_DATA_DIR}/bytestash/snippets.db" bytestash.bak
sqlite_backup "${DOCKER_DATA_DIR}/retroassembly/retroassembly.sqlite" retroassembly.bak

run_autorestic -v --ci backup -a
