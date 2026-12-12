# Network addresses

Taken from the compose files and `shared.env` files in this repo. Update this
page when an address changes.

## Hosts

| Host      | Address       |
| --------- | ------------- |
| raspberry | 192.168.1.212 |
| framboesa | 192.168.1.39  |
| datengrab | 192.168.1.14  |
| cloudy    | VPS           |
| wolke     | VPS           |

This is each host's `HOST_IP`. Published ports are bound to this address only,
so a service on a host does not answer on any other address the host picks up.

## Macvlan addresses

Containers with their own address on the LAN or on VLAN 5, taken from the
compose files. Nothing else needs a fixed address; the rest is reached through
Traefik or the host's `HOST_IP`.

| Host      | Container  | IP                                                 |
| --------- | ---------- | -------------------------------------------------- |
| raspberry | hass       | 192.168.1.246, 2a02:169:4bce::4e81:beff:fe81:babe  |
| raspberry | hass       | 192.168.5.200, 2a02:169:4bce:2:4e81:beff:fe81:babe |
| raspberry | technitium | 192.168.5.201, 2a02:169:4bce:2::201                |
| framboesa | technitium | 192.168.5.202, 2a02:169:4bce:2::202                |
| framboesa | homebridge | 192.168.1.241                                      |
| datengrab | jellyfin   | 192.168.1.231                                      |

The networks behind them:

- raspberry: `main_macvlan` on `eth0` (192.168.1.0/24) and `servers_macvlan` on
  `eth0.5` (VLAN 5, 192.168.5.0/24). `hass` is on both.
- framboesa: `macvlan_1` on `eth0` and `macvlan_5` on `eth0.5`.
- datengrab: `media-macvlan` on `bond0` (192.168.1.0/24).

A Docker host cannot talk to its own macvlan containers over the parent
interface. On `eth0` (VLAN 1) that still holds: test those addresses from another
machine. That is why VictoriaMetrics on raspberry scrapes `jellyfin` directly.

## VLAN 5 on the Pis

Neither Pi has an address of its own on VLAN 5. `eth0.5` is up only as the parent
of the macvlan networks; in NetworkManager its connection has
`ipv4.method disabled` and `ipv6.method disabled`. With no on-link route to
192.168.5.0/24, the host reaches VLAN 5, its own containers included, through
the gateway on VLAN 1:

    $ ip route get 192.168.5.201
    192.168.5.201 via 192.168.1.1 dev eth0 src 192.168.1.212

If `eth0.5` gets an address again (DHCP, SLAAC, a rebuilt host), the host answers
its own VLAN 5 containers directly over the parent, the replies are dropped, and
anything those containers open towards `HOST_IP` hangs until it times out. The
first thing to break is the Technitium login: its OIDC client fetches
`auth.${DOMAIN}` from 192.168.1.212 through the UDM.

The `technitium` containers take their default route from the VLAN 5 macvlan
(on raspberry through `gw_priority: 10`; on framboesa it is the only network),
so their traffic, DNS replies included, always passes the UDM. On raspberry the `servers` bridge stays for Traefik, Authentik and the
metrics scrape, which are on that bridge's own subnet.

## Firewall rules that this depends on

Set in the UniFi zone-based firewall, not in this repo:

- Allow DNS (TCP/UDP 53, TCP 853) from the Servers network to External.
- Block DNS (TCP/UDP 53, TCP 853) from every other Internal network to External,
  so clients have to use Technitium. The allow sits above the block.
- Allow 192.168.5.201 to 192.168.1.212 on TCP 443, for the Technitium OIDC
  login above.
