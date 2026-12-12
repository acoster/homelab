# composelint

Checks the compose files in `hosts/` for conflicts between stacks and hosts.
CI runs it on every push.

The compose files are loaded with the official
[compose-go](https://github.com/compose-spec/compose-go) library, so `extends`,
`${VAR}` interpolation, port syntax and profiles behave as they do in Docker
Compose, and services with a profile are checked too. Each stack gets its own
`.env`. The values in `secrets.enc.env` are never read: every key in it becomes
a `${KEY}` placeholder.

## Use

```sh
go -C tools/composelint run .       # exit 1 on conflicts; warnings do not fail
go -C tools/composelint test ./...
```

## Checks

It checks things no single compose file can show, because each stack is
validated on its own:

- The same port published twice on one host. A bind to all addresses overlaps
  every specific address.
- The same static IP or MAC on two services. IPs are LAN-wide, except in
  Docker's default bridge range (172.16.0.0/12), where they only need to be
  unique per host and network.
- The same `container_name` twice on one host.
- The same Traefik router, service or middleware name defined by two services.
  This is stricter than Traefik, which keeps a namespace per provider, but it
  keeps names safe to move between hosts.
- The same Traefik hostname served by two services. Several routers for one
  host inside one service are fine. Hostnames with a `${PLACEHOLDER}` are
  skipped, because the real value is secret and differs per host.

One check only warns, and never fails the run: a service with a Traefik router
that has neither the `middlewares-authentik` middleware nor a (non-negated)
`ClientIP` rule, and no `x-auth` annotation. For an app that protects itself,
record that you checked, on the service:

```yaml
bambuddy:
  x-auth: oidc # or: app | api-key | public
```

`oidc` is SSO configured in the app, `app` its own login, `api-key` a secret
in the request (arr `-api` routers, webhooks) and `public` intentionally open.
Compose ignores `x-` fields, so this does not recreate containers. It is a
claim you maintain, not something the tool verifies.

It cannot see anything outside the compose files: ports used by the OS or by
`network_mode: host` containers, or addresses handed out by DHCP.
