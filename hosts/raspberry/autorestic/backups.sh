#!/bin/bash
set -euo pipefail

HOMELAB_HOST=raspberry
REPO_DIR=${REPO_DIR:-/opt/homelab}
# shellcheck source=common/autorestic/lib.sh
source "${REPO_DIR}/common/autorestic/lib.sh"
homelab_sync "$@"

DOCKER_DATA_DIR=${DOCKER_DATA_DIR:-/var/lib/docker-data}
OUTPUT_DIR=${DOCKER_DATA_DIR}/backups

docker exec linkding python manage.py full_backup /etc/linkding/data/backups/backup.zip
docker exec authentik_db pg_dump -U authentik authentik > "${OUTPUT_DIR}/authentik_backup.sql"
docker exec miniflux-db pg_dump -U miniflux miniflux > "${OUTPUT_DIR}/miniflux.sql"

sqlite_backup "${DOCKER_DATA_DIR}/homebox/homebox.db" homebox.bak
sqlite_backup "${DOCKER_DATA_DIR}/grafana-data/grafana.db" grafana.bak

dpkg --get-selections > "${OUTPUT_DIR}/installed_packages.txt"

run_autorestic --ci backup -a
