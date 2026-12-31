# shellcheck shell=bash
# Shared by hosts/<host>/autorestic/backup*.sh and check.sh, which source it
# after setting HOMELAB_HOST. Not run on its own.
#
# Bash reads a sourced file whole before running it, so resetting the repo
# while this file is in use is safe.

# cron runs jobs with PATH=/usr/bin:/bin, which misses tools installed in
# /usr/local/bin (sops on raspberry), so the backup failed at its last step.
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${PATH}"

REPO_DIR=${REPO_DIR:-/opt/homelab}
AUTORESTIC_DIR="${REPO_DIR}/hosts/${HOMELAB_HOST:?set HOMELAB_HOST before sourcing}/autorestic"

# Brings the repo up to date with main, then runs the fresh copy of the calling
# script in place of this one. Call it first, as `homelab_sync "$@"`. The
# exec means bash never reads the old copy of the script past this point,
# which matters because bash reads scripts incrementally. In the fresh copy
# HOMELAB_REPO_SYNCED is set, so this returns straight away.
homelab_sync() {
  if [[ "${HOMELAB_REPO_SYNCED:-0}" == "1" ]]; then
    return
  fi
  local self
  self=$(realpath "$0")
  git -C "${REPO_DIR}" fetch origin main --prune
  git -C "${REPO_DIR}" reset --hard origin/main
  git -C "${REPO_DIR}" clean -fd -e "*.lock" -e "*autorestic.lock"
  export HOMELAB_REPO_SYNCED=1
  exec "${self}" "$@"
}

# Copies a live SQLite database to $OUTPUT_DIR/<name>, safely while it is in
# use. restic skips *.db, so this copy is what gets backed up.
sqlite_backup() {
  sqlite3 "$1" ".backup '${OUTPUT_DIR:?}/$2'"
}

# Docker creates a missing bind-mount source as a directory, and autorestic
# then fails with "is a directory". Make sure the lock file is a file (an empty
# one is fine: autorestic fills it in). rmdir only removes an empty directory;
# anything else stops the script.
ensure_lock_file() {
  local lock="${AUTORESTIC_DIR}/autorestic.lock.yml"
  if [[ -d "${lock}" ]]; then
    rmdir "${lock}"
  fi
  if [[ ! -e "${lock}" ]]; then
    touch "${lock}"
  fi
}

# Runs autorestic in this host's autorestic container with the given
# arguments, for example `run_autorestic --ci backup -a`. If it fails, sends the
# end of its output to healthchecks.io with the failure ping, and returns its
# exit code. (The start and success pings are hooks in autorestic.yml.)
#
# Use `backup -a`, not `cron`: autorestic's cron command ignores backup errors
# and exits 0. Needs `set -o pipefail`, which the calling scripts set.
run_autorestic() {
  local log status=0
  ensure_lock_file
  log=$(mktemp)
  (
    cd "${AUTORESTIC_DIR}" || exit
    sops exec-env secrets.enc.env \
      "docker compose run --rm -T --name autorestic-cron autorestic autorestic $*"
  ) 2>&1 | tee "${log}" || status=$?
  if ((status != 0)); then
    ping_failure "${log}" || echo "WARNING: healthchecks.io failure ping failed" >&2
  fi
  rm -f "${log}"
  return "${status}"
}

# Pings HC_PING_URL's /fail with the last 10 kB of the given file as the body.
ping_failure() {
  (
    cd "${AUTORESTIC_DIR}" || exit
    export FAILURE_LOG="$1"
    # shellcheck disable=SC2016 # expanded by the shell sops starts
    sops exec-env secrets.enc.env '
      tail -c 10000 "${FAILURE_LOG}" |
        curl -fsS -m 10 --retry 3 --data-binary @- "${HC_PING_URL:?}/fail" > /dev/null
    '
  )
}

# Weekly integrity check of every backend. Each run verifies the repository
# structure (snapshots, trees, pack index) and reads 1/N of the data packs,
# rotating by ISO week, so a weekly run reads all data every N weeks
# (CHECK_SUBSETS, default 10). Pings HC_CHECK_URL from the host's secrets.
autorestic_check() {
  local subsets="${CHECK_SUBSETS:-10}"
  SUBSET="$((10#$(date +%V) % subsets + 1))/${subsets}"
  export SUBSET
  ensure_lock_file
  (
    cd "${AUTORESTIC_DIR}" || exit
    # shellcheck disable=SC2016 # expanded by the shell sops starts
    sops exec-env secrets.enc.env '
      ping() { curl -fsS -m 10 --retry 3 "${HC_CHECK_URL:?}${1:-}" > /dev/null; }
      ping /start
      if docker compose run --rm -T --name autorestic-check autorestic \
        autorestic --ci exec -va -- check --read-data-subset="${SUBSET}"; then
        ping
      else
        ping /fail
        exit 1
      fi
    '
  )
}
