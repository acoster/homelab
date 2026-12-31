#!/bin/bash
set -euo pipefail

HOMELAB_HOST=datengrab
REPO_DIR=${REPO_DIR:-/opt/homelab}
PATH=$PATH:/var/services/homes/coster/bin # sops and sqlite3 on the Synology
# shellcheck source=common/autorestic/lib.sh
source "${REPO_DIR}/common/autorestic/lib.sh"
homelab_sync "$@"

DOCKER_DATA_DIR=${DOCKER_DATA_DIR:-/volume1/docker}
OUTPUT_DIR=${DOCKER_DATA_DIR}/backups

echo "Exporting synology config"
sudo rm -f "${OUTPUT_DIR}/datengrab.dss"
sudo /usr/syno/bin/synoconfbkp export --filepath="${OUTPUT_DIR}/datengrab.dss"

echo "Exporting SQLite databases"
sqlite_backup "${DOCKER_DATA_DIR}/bricktracker/data/app.db" bricktracker.bak
sqlite_backup "${DOCKER_DATA_DIR}/gyroidvault/gyroidvault.db" gyroidvault.bak
sqlite_backup "${DOCKER_DATA_DIR}/paperless-gpt/db/modification_history.db" paperless-gpt.bak
sqlite_backup "${DOCKER_DATA_DIR}/jellyfin/config/data/jellyfin.db" jellyfin.bak
for i in sonarr radarr prowlarr lidarr; do
  sqlite_backup "${DOCKER_DATA_DIR}/$i/$i.db" "$i.bak"
done

echo "Exporting paperless DB"
# The password comes from the stack's secrets (sops exec-env runs the command in
# a shell with them exported), not from the db container's environment, which
# keeps the old value until the container is recreated. -T: no TTY, so cron
# can't turn the dump's line endings into \r\n.
(
  cd "${REPO_DIR}/hosts/datengrab/paperless"
  # shellcheck disable=SC2016 # expanded by the shell sops starts
  sops exec-env secrets.enc.env 'docker compose exec -T db mariadb-dump --single-transaction -u paperless -p"${MARIADB_PASSWORD:?}" paperless'
) > "${OUTPUT_DIR}/paperless.sql"

echo "Running autorestic"
run_autorestic --ci backup -a
