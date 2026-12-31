# Restore runbook

Written from the repo and the current setup, and tested in a restore drill
(issue #50, November 2026).

## 1. What runs where

| Host      | Role                                                                                                                                     |
| --------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| raspberry | Edge and main dev host: Traefik, Authentik, CrowdSec, Technitium (DNS), Redis, apps, monitoring, doco-cd                                 |
| framboesa | Second DNS, bytestash, homebridge, netbox, shlink (go.coster.ch), retroassembly, spoolman, bambu-connect, Gatus                          |
| datengrab | Synology NAS (DSM): media stack, paperless, bricktracker, gyroidvault, kop                                                               |
| cloudy    | VPN exit node, GoToSocial (m.coster.ch; SQLite and media in `gotosocial/storage`, backed up by autorestic) and Monica (monica.coster.ch) |
| wolke     | n8n (n8n.coster.ch; SQLite in `$DOCKER_DATA_DIR/n8n`, backed up by autorestic) behind its own Traefik and CrowdSec                       |

Deployment is GitOps: each host runs doco-cd, which polls `main` every 5
minutes and applies the stacks listed in `.doco-cd.<host>.yaml`. Secrets are
`*.enc.env` files (sops + age). `$DOCKER_DATA_DIR` is `/var/lib/docker-data` on
raspberry and framboesa, `/volume1/docker` on datengrab.

Addresses are in the repo: each host's `HOST_IP` is in `hosts/<host>/shared.env`,
and containers with their own macvlan address have it as `ipv4_address` in their
compose file.

The setup also depends on rules in the UniFi zone-based firewall, which are not
in this repo:

- Allow DNS (TCP/UDP 53, TCP 853) from the Servers network (VLAN 5) to External.
- Allow DNS (TCP/UDP 53) from raspberry (192.168.1.212) to External, so
  Traefik's ACME DNS challenge can query 1.1.1.1 and 1.0.0.1 (the `resolvers`
  in `traefik.toml`). Without it, issuing and renewing the `*.h.coster.ch`
  certificate times out, which only shows up when a certificate is due.
- Block DNS (TCP/UDP 53, TCP 853) from every other Internal network to External,
  so clients have to use Technitium. Both allows sit above the block.
- Allow 192.168.5.201 to 192.168.1.212 on TCP 443, so Technitium on raspberry can
  reach Authentik for its OIDC login.

## 2. Keys you need first

Everything else depends on these. Check that you have an offline copy of each.

1. **The admin age key.** It decrypts every `*.enc.env` in the repo. It is the
   root of recovery. An offline copy is in 1Password.
2. **Host age keys.** Each host's `hosts/<host>/doco-cd/secrets.enc.env` contains
   `SOPS_AGE_KEY`, that host's own key. doco-cd uses it to decrypt every other
   secret and deploy the stacks, so a rebuild only needs the admin key once, to
   start doco-cd. The same key is also kept as a file for host scripts that call
   `sops exec-env` (backups, checks, manual compose commands):
   `/var/lib/docker-data/age_key` on raspberry and framboesa, and
   `/var/services/homes/coster/.config/sops/age/keys.txt` on datengrab, and
   `/root/.config/sops/age/keys.txt` (sops' default for root) on wolke. The Pi key
   files are inside the data backup, which you can only open with a key first. The
   datengrab file is not backed up. If a host key is lost, make a new key, put its
   public key in `.sops.yaml`, and run `sops updatekeys` on that host's files using
   the admin key.
3. **Restic repository passwords** are in each host's `autorestic/secrets.enc.env`
   (`AUTORESTIC_<BACKEND>_RESTIC_PASSWORD`), so you need key 1 or a surviving host
   key before you can open any backup.
4. **The rsync.net / datengrab SSH key and SSH config** (aliases `rsyncnet` and
   `datengrab`) live in `$DOCKER_DATA_DIR/restic-ssh` on each host, which is inside
   the backup it unlocks. An emergency SSH key is also kept in 1Password and is known
   to work with both rsync.net and datengrab. The SSH config is stored separately in
   a safe place too, and is short enough to rewrite by hand if needed.
5. **`GIT_AUTH_TOKEN`** for doco-cd is in
   `hosts/<host>/doco-cd/secrets.enc.env`.

## 3. Where the backups are

| Host      | Repositories                                                  | Nightly run (crontab or DSM) |
| --------- | ------------------------------------------------------------- | ---------------------------- |
| framboesa | `rsyncnet:framboesa-backup`, `datengrab:pi_backups/framboesa` | 02:00                        |
| raspberry | `rsyncnet:raspberry-backup`, `datengrab:pi_backups/raspberry` | 03:00                        |
| datengrab | `rsyncnet:datengrab-backup`, `hetzner:datengrab-backup`       | 05:01                        |
| cloudy    | `rsyncnet:cloudy-backup`, `hetzner:cloudy-backup`             | 04:13                        |
| wolke     | `hetzner:wolke-backup` (rsync.net to follow)                  | 04:43                        |

Retention: 7 daily, 4 weekly, 6 monthly. Each run first exports database dumps
(section 6), then runs autorestic. Weekly `check.sh` runs verify repository
integrity; see the README.

Paths inside a snapshot: `/backup_source/bind_mounts/<dir>` is
`$DOCKER_DATA_DIR/<dir>` on raspberry and framboesa. On datengrab the folders are
mounted directly, for example `/backup_source/backups` and `/backup_source/paperless`.
Host files are under `/backup_source/host/...`.

## 4. Reading from a backup

On a machine with restic and the SSH config:

    export RESTIC_REPOSITORY=sftp:rsyncnet:raspberry-backup
    export RESTIC_PASSWORD=...        # from the sops-decrypted secrets
    restic snapshots
    restic ls latest /backup_source/bind_mounts/backups
    restic restore latest --target /restore \
      --include /backup_source/bind_mounts/grafana-data

On a working host, use the autorestic container instead:

    cd /opt/homelab/hosts/raspberry/autorestic
    sops exec-env secrets.enc.env \
      'docker compose run --rm -T autorestic autorestic exec -b rsyncnet -- ls latest'

## 5. Rebuilding a blank host

1.  Install the OS and packages. The Pis are set up by hand, so there is no
    automation to rely on. The `installed_packages.txt` file in the backups folder
    lists the `dpkg` selections.
2.  Install docker, git, sops, age and sqlite3.
3.  On the Pis, create the VLAN 5 interface with no address. Docker's macvlan
    networks for VLAN 5 use `eth0.5` as their parent, so it has to exist and be
    up, but the host itself must not have an address on it:

         sudo nmcli connection add type vlan con-name vlan5 \
           ifname eth0.5 dev eth0 id 5 \
           ipv4.method disabled ipv6.method disabled
         sudo nmcli connection up vlan5

    With an address on `eth0.5`, the host answers its own VLAN 5 containers
    directly over the parent interface, which a macvlan parent cannot do, and
    the replies are lost. Anything those containers open towards `HOST_IP` then
    hangs; the first thing to break is the Technitium login. Without one, the
    host reaches VLAN 5 through the gateway. Check:

         ip -br addr show eth0.5        # UP, no address
         ip route get 192.168.5.201     # via 192.168.1.1 dev eth0

4.  Get the admin age key from 1Password. You only need it to decrypt the host's
    `doco-cd/secrets.enc.env` below. Afterwards, recreate the host's key file at
    its path from section 2 (the value of `SOPS_AGE_KEY` in those secrets), and on
    the Pis point `SOPS_AGE_KEY_FILE` at it or copy it to `~/.config/sops/age/keys.txt`.
5.  Clone the repo to `/opt/homelab`.
6.  Restore `restic-ssh`, then restore the data you need into `$DOCKER_DATA_DIR`
    (section 4). Skip dumps for now.
7.  Start doco-cd from `hosts/<host>/doco-cd`, decrypting with the admin key:

         cd /opt/homelab/hosts/<host>/doco-cd
         SOPS_AGE_KEY_FILE=<admin key file> sops exec-env secrets.enc.env \
           'docker compose --all-resources up -d'

    On raspberry this stack also creates the shared `servers` network, so nothing
    else has to be started first. `--all-resources` is a global Compose option, so
    it goes before `up` (after it, Compose says `unknown flag`). It makes Compose
    create every network the stack declares, even ones no service uses. The
    `servers` network is used by doco-cd, so it would be created anyway; the flag
    is a safeguard if more networks are added to this stack.

    Because doco-cd carries `SOPS_AGE_KEY` and `GIT_AUTH_TOKEN`, it takes over from
    here. On startup it pulls the latest `main` and updates the containers of every
    stack in `.doco-cd.<host>.yaml`, so you don't wait for the 5-minute poll.
    Restarting doco-cd triggers the same run at any time.

8.  Once the stacks are up, restore the databases (section 6). The dump restores
    need the database containers running, so for each service stop the app, load
    the dump or copy the `.bak` into place, then start the app again.
9.  On raspberry, install the Traefik logrotate rule, which doco-cd does not
    deploy (see the comment in `hosts/raspberry/logrotate/traefik`):

         sudo install -m 644 -o root -g root \
           /opt/homelab/hosts/raspberry/logrotate/traefik /etc/logrotate.d/traefik

10. Install the host's crontab (nightly backup and weekly `restic check`). This
    replaces root's crontab with the file; datengrab uses DSM's Task Scheduler
    instead:

         sudo crontab /opt/homelab/hosts/<host>/crontab

11. On the Pis, install the host firewall. It filters only traffic addressed to
    the host itself (SSH and the `network_mode: host` containers); Docker
    handles published ports, and macvlan containers bypass the host. The
    drop-in stops Debian's `nftables.service` from running `nft flush ruleset`
    on stop, which would also delete Docker's rules:

         sudo install -m 644 /opt/homelab/hosts/<host>/nftables.conf /etc/nftables.conf
         sudo install -D -m 644 /opt/homelab/common/nftables/nftables-service.conf \
           /etc/systemd/system/nftables.service.d/override.conf
         sudo systemctl daemon-reload
         sudo systemctl enable --now nftables

    After changing `nftables.conf`, install it again and run
    `sudo systemctl reload nftables`.

12. Verify: Gatus is green, healthchecks.io is receiving pings, you can log in
    through Authentik, and DNS resolves on both DNS hosts.

## 6. Databases

Dumps are written to `$DOCKER_DATA_DIR/backups` (datengrab: `/volume1/docker/backups`)
before every backup. Stop the service, restore, then start it.

| Service                          | File in snapshot                   | Restore                                                                                          |
| -------------------------------- | ---------------------------------- | ------------------------------------------------------------------------------------------------ |
| authentik                        | `authentik_backup.sql` (raspberry) | start only `authentik_db`, then `docker exec -i authentik_db psql -U authentik authentik < file` |
| miniflux                         | `miniflux.sql` (raspberry)         | same with `miniflux-db`, user and database `miniflux`                                            |
| paperless                        | `paperless.sql` (datengrab)        | `docker compose exec -T db sh -c 'mariadb -u paperless -p"$MARIADB_PASSWORD" paperless' < file`  |
| homebox                          | `homebox.bak` (raspberry)          | copy to `homebox/homebox.db`                                                                     |
| grafana                          | `grafana.bak` (raspberry)          | copy to `grafana-data/grafana.db`, owner `1000:1000`                                             |
| netbox                           | `netbox.sql` (framboesa)           | same with `netbox-db`, user and database `netbox`                                                |
| shlink                           | `shlink.sql` (framboesa)           | same with `shlink-db`, user and database `shlink`                                                |
| bytestash                        | `bytestash.bak` (framboesa)        | copy to `bytestash/snippets.db`                                                                  |
| retroassembly                    | `retroassembly.bak` (framboesa)    | copy to `retroassembly/retroassembly.sqlite`                                                     |
| monica                           | `monica.bak` (cloudy)              | copy to `monica/storage/database.sqlite`                                                         |
| n8n                              | `n8n.bak` (wolke)                  | copy to `n8n/database.sqlite`, delete any `database.sqlite-wal` and `-shm` next to it            |
| bricktracker                     | `bricktracker.bak` (datengrab)     | copy to `bricktracker/data/app.db`                                                               |
| gyroidvault                      | `gyroidvault.bak` (datengrab)      | copy to `gyroidvault/gyroidvault.db`                                                             |
| paperless-gpt                    | `paperless-gpt.bak` (datengrab)    | copy to `paperless-gpt/db/modification_history.db`                                               |
| jellyfin                         | `jellyfin.bak` (datengrab)         | copy to `jellyfin/config/data/jellyfin.db`                                                       |
| sonarr, radarr, prowlarr, lidarr | `<app>.bak` (datengrab)            | copy to `<app>/<app>.db`                                                                         |

For every `.bak`, copy it over the live database file with the container stopped,
set the owner from the table below, then start the container. These are the owners
(`uid:gid`) of the live files, read with `ls -ln`:

| Service                                     | Owner           |
| ------------------------------------------- | --------------- |
| homebox                                     | `0:0`           |
| bytestash                                   | `0:0`           |
| retroassembly                               | `0:0`           |
| bricktracker                                | `0:0`           |
| gyroidvault                                 | `0:0`           |
| grafana                                     | `1000:1000`     |
| monica (the whole `monica/storage/` folder) | `33:33`         |
| n8n (the whole `n8n/` folder)               | `1000:1000`     |
| paperless-gpt                               | `10001:10001`   |
| jellyfin                                    | `297536:297536` |
| sonarr, radarr, prowlarr, lidarr            | `1028:100`      |
| linkding (the whole `linkding/` folder)     | `33:33`         |

Files copied as root already end up as `0:0`. For the others, run
`chown <owner> <file>` after copying (for linkding, `chown -R 33:33 linkding/`
after extracting the zip). The datengrab IDs (`1028:100`, `297536`) are Synology's,
so check them again if you ever rebuild DSM.

Services with their own backups, not covered by the dumps above:

- **linkding:** `linkding/backups/backup.zip`, made by `full_backup` (database,
  assets, favicons and previews). To restore, stop linkding, move the existing
  `linkding/` folder aside, extract the zip into a new `linkding/` folder, and start
  it again. The folder is mounted at `/etc/linkding/data`, which is what linkding's
  [backup docs](https://linkding.link/backups/) describe.
- **Home Assistant:** backups are in the `backups` folder of the config directory,
  so `hass/config/backups`, which is inside the file backup. In the UI, go to
  Settings > System > Backups and restore the file, or choose "Upload backup" on a
  fresh install's welcome screen. You need the backup's encryption key from its
  emergency kit. See the [HA docs](https://www.home-assistant.io/common-tasks/general/backups/#restoring-a-backup).
  Those docs are written for Home Assistant OS and don't cover a plain Container
  install, so if the UI restore doesn't work, fall back to restoring the `hass/config`
  folder from restic. Only the recorder history (`home-assistant_v2.db`) is lost.
  The encryption key is kept in 1Password.
- **Bambuddy:** a scheduled backup writes a ZIP (database, print archives and
  library files) into one of Bambuddy's bind mounts (`bambuddy/backups` is mounted
  for this). To restore, open Settings > Backup & Restore > Restore Backup, pick
  the ZIP, wait for it to finish and restart Bambuddy when asked. Restore into the
  same Bambuddy version or a newer one, never an older one. See the
  [Bambuddy docs](https://wiki.bambuddy.cool/features/backup/#full-restore).
- **spoolman:** its own backups folder under `spoolman/`. Restore by replacing `spoolman.db` per its docs.
- **Synology settings:** `datengrab.dss`, created by `synoconfbkp`. Restore through DSM's configuration restore.

## 7. Not backed up (and what to do instead)

- **CrowdSec database:** regenerates. The config is backed up
  (`crowdsec/config` under `$DOCKER_DATA_DIR`, on raspberry and cloudy); the
  `hub/` folder is re-downloaded at startup.
- **CrowdSec firewall bouncer (raspberry):** bans are enforced by
  `crowdsec-firewall-bouncer-iptables`, installed on the host (not in Docker, not in
  this repo). After the infra stack is up, run this on raspberry:
  1. Install it from CrowdSec's apt repository:
     `sudo apt install crowdsec-firewall-bouncer-iptables`.
  2. Register it with the CrowdSec container and copy the key it prints:
     `docker exec crowdsec cscli bouncers add <name>`.
  3. In `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml` set
     `mode: iptables`, `api_url: http://127.0.0.1:8989/` (the container's LAPI,
     published only on localhost), `api_key: <the key from step 2>` and
     `iptables_chains` to `INPUT` and `DOCKER-USER`. `DOCKER-USER` is what drops
     banned IPs before they reach ports Docker publishes, such as Traefik's. Leave
     IPv6 on.
  4. `sudo systemctl restart crowdsec-firewall-bouncer`. Check that
     `sudo iptables -S` shows `-A INPUT -j CROWDSEC_CHAIN` and
     `-A DOCKER-USER -j CROWDSEC_CHAIN`, and that `docker exec crowdsec cscli bouncers list`
     shows the bouncer with a recent last pull.

  The key is not kept in this repo: register a new one when rebuilding.

- **CrowdSec firewall bouncer (cloudy):** the same idea, with the nftables
  bouncer. After the infra stack is up, run this on cloudy:
  1. `sudo apt install crowdsec-firewall-bouncer-nftables` (CrowdSec's apt
     repository).
  2. `docker exec crowdsec cscli bouncers add <name>` and copy the key.
  3. In `/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml` set
     `mode: nftables`, `api_url: http://127.0.0.1:8989/`, `api_key: <the key>`,
     and make sure `nftables_hooks` lists both `input` and `forward`. `forward`
     is what drops banned IPs before they reach ports Docker publishes. Leave
     IPv6 on.
  4. `sudo systemctl restart crowdsec-firewall-bouncer`. Check that
     `sudo nft list ruleset` has CrowdSec chains on the input and forward hooks,
     and that `docker exec crowdsec cscli bouncers list` shows a recent last pull.

- **CrowdSec firewall bouncer (wolke):** exactly as on cloudy above (nftables,
  LAPI on `127.0.0.1:8989`).

- **VictoriaMetrics, VictoriaLogs, Redis cache, Traefik logs:** history only.
- **Redis users and routes:** Redis (raspberry) starts empty after a rebuild;
  traefik-kop on datengrab and framboesa republishes their routes into it (the
  other routes come from Docker labels and files), so there is nothing to restore. The users are generated at start-up from
  `hosts/raspberry/infra/secrets.enc.env`: `REDIS_ADMIN_USERNAME` and
  `REDIS_ADMIN_PASSWORD` (full access), `REDIS_TRAEFIK_PASSWORD` (Traefik, read-only
  on `traefik*` keys) and `REDIS_KOP_PASSWORD` (traefik-kop; the same value is in
  the datengrab and framboesa `hosts/<host>/infra/secrets.enc.env`). The `default`
  user is off. For manual access, run this on raspberry:

         docker exec -it redis sh -c \
           'REDISCLI_AUTH="$REDIS_ADMIN_PASSWORD" redis-cli --user "$REDIS_ADMIN_USERNAME"'

  `ACL LOG` shows any command a client was denied.

- **Gatus history** on both Pis: history only. The config is in git.
- **Raw Postgres and MariaDB data folders:** the dumps replace them.
- **Certificates:** `traefik/acme.json` is gitignored but is inside the data
  backup. If it is lost, Traefik re-issues it, through the Cloudflare DNS
  challenge on raspberry and the HTTP challenge on cloudy. Traefik runs with
  `cap_drop: ALL`, so after restoring, the `traefik` data directory and
  `acme.json` must be owned by root, or Traefik logs "permission denied" and
  serves its self-signed certificate. To fix it:

         sudo chown -R root:root /var/lib/docker-data/traefik

## 8. Practising

Repeat the restore drill at least once a year: restore one small service (for example bytestash)
from `latest` into a scratch directory and confirm it opens. Record the date of
each drill here.

- 2026-11-16: first drill (issue #50).
