# Grafana Alloy

This app runs [Grafana Alloy][alloy] on Home Assistant OS. It sends:

- the **host journal** (Home Assistant Core, the Supervisor, apps and the
  operating system) to a Loki push endpoint, and
- **Home Assistant's Prometheus metrics** to a Prometheus remote-write
  endpoint,

both over mutual TLS (mTLS), to a monitoring server called Rufus here. The app
only makes outgoing connections; it publishes no ports.

## Installation

1. In Home Assistant, go to **Settings → Apps → App store**, open the menu
   (⋮) → **Repositories**, and add `https://github.com/garath/ha-alloy`.
2. Install **Grafana Alloy**.
3. Fill in the options (below), including the certificates, and save.
4. Start the app and read its **Log** tab. A good start looks like:

   ```text
   [ha-alloy] Client certificate CN=parents-pi, valid until ...
   [ha-alloy] Reading the journal in /var/log/journal with group ID ...
   [ha-alloy] Rufus is reachable at 100.64.0.17:9274.
   [ha-alloy] Rufus is reachable at 100.64.0.17:9273.
   [ha-alloy] Sending logs to https://100.64.0.17:9274/loki/api/v1/push as host=parents-pi (journal priority 0-5).
   ```

   If an option is wrong, the app stops with a message naming it.

5. For metrics, Home Assistant's [Prometheus integration][prometheus] must be
   enabled (`prometheus:` in `configuration.yaml`). Its `filter:` decides which
   entities are exported; this app does not filter.

## Options

| Option | Default | Description |
| --- | --- | --- |
| `host` | (required) | Value of the `host` label on every log line and metric, such as `homeassistant` or `parents-pi`. Lowercase letters, digits and inner hyphens. Should match the certificate's CN; the app warns if it does not. |
| `rufus_address` | (required) | Rufus's IPv4 address or DNS name, without scheme or port. For a Pi that reaches Rufus only over Tailscale, use Rufus's **Tailscale IPv4 address** (MagicDNS names do not resolve inside apps). Either address works on the LAN. |
| `server_name` | `monitoring.rufus.internal` | Name in Rufus's server certificate. The app verifies the certificate against this name, not against `rufus_address`. |
| `loki_port` | `9274` | Port of Rufus's Loki push receiver (`https://<rufus_address>:<port>/loki/api/v1/push`). |
| `prometheus_port` | `9273` | Port of Rufus's Prometheus remote-write receiver (`https://<rufus_address>:<port>/api/v1/metrics/write`). |
| `ca_certificate` | (required) | PEM certificate of Rufus's private CA. Used to verify Rufus and the client certificate. |
| `client_certificate` | (required) | PEM client certificate for this Pi, signed by the CA, with `extendedKeyUsage=clientAuth`. |
| `client_key` | (required) | PEM private key of the client certificate, unencrypted. Shown masked in the UI. |
| `journal_max_priority` | `5` | Send journal entries with this priority or more severe: 0 emerg, 1 alert, 2 crit, 3 error, 4 warning, 5 notice, 6 info, 7 debug. `5` matches Rufus's own agents. |
| `metrics_enabled` | `true` | Send Home Assistant's Prometheus metrics. Set to `false` to send logs only, for example while Rufus still scrapes this Pi directly. |
| `scrape_interval` | `60s` | How often to read Home Assistant's metrics: a whole number of seconds, minutes or hours (`s`, `m`, `h`), from `10s` to `1h`. |
| `heartbeat_enabled` | `true` | Write a log pipeline heartbeat every five minutes (see [Heartbeat](#heartbeat)). |
| `log_level` | `info` | Alloy's own log level: `debug`, `info`, `warn` or `error`. |

Every option is validated when the app starts; values reach Alloy only through
environment variables read by a fixed configuration, never as configuration
text.

### Labels

Log lines carry `host`, `job="homelab-journal"`, `unit` (systemd unit),
`syslog_identifier`, `level` (`emerg`, `alert`, `crit`, `error`, `warning`,
`notice`, `info`, `debug`) and, for container output, `container` (for example
`homeassistant`, `hassio_supervisor` or `addon_<id>`).

Metrics carry `job="homeassistant"`, `host` and `instance="supervisor"`, plus
the labels Home Assistant exports.

## Certificates

Rufus's CA issues one client certificate per Pi with `CN=<host>` and
`extendedKeyUsage=clientAuth`. The app checks at start that the key matches the
certificate, that the CA signed it, that it is valid now and allowed for client
authentication, and warns 30 days before it expires. It never logs certificate
or key contents.

**Why options rather than files:** the CA, certificate and key are app options
(the key has the `password` type, so the UI masks it). Options can be set
through the Supervisor API, so Ansible can install and renew certificates
without copying files to the Pi. Files in the app's configuration folder would
not be more private: Home Assistant backs up that folder with the app, just as
it backs up the options. Either way the key is in Home Assistant backups, so
keep backups encrypted (the default since Home Assistant 2025.1) and keep the
backup encryption key safe. The app itself copies the TLS material to memory
(`/tmp` is tmpfs), readable only by Alloy.

### Entering PEM text

The UI shows each option as a single line. Paste the whole PEM block,
including the `-----BEGIN ...-----` and `-----END ...-----` lines; the app
accepts real line breaks, `\n` sequences, or a block whose line breaks became
spaces. To keep the line breaks, use **⋮ → Edit in YAML** on the Configuration
tab:

```yaml
client_certificate: |
  -----BEGIN CERTIFICATE-----
  MIIB...
  -----END CERTIFICATE-----
```

### Setting options through the Supervisor API

Through Home Assistant's WebSocket API, as an administrator, the
`supervisor/api` command sets all options at once (replace the slug if the
repository URL differs):

```json
{
  "id": 1,
  "type": "supervisor/api",
  "endpoint": "/addons/caddb1d1_ha_alloy/options",
  "method": "post",
  "data": {
    "options": {
      "host": "parents-pi",
      "rufus_address": "100.64.0.17",
      "server_name": "monitoring.rufus.internal",
      "loki_port": 9274,
      "prometheus_port": 9273,
      "ca_certificate": "-----BEGIN CERTIFICATE-----\n...",
      "client_certificate": "-----BEGIN CERTIFICATE-----\n...",
      "client_key": "-----BEGIN PRIVATE KEY-----\n...",
      "journal_max_priority": 5,
      "metrics_enabled": true,
      "scrape_interval": "60s",
      "heartbeat_enabled": true,
      "log_level": "info"
    }
  }
}
```

Then restart the app (`/addons/caddb1d1_ha_alloy/restart`, method `post`).

## Network and Tailscale

The app runs on the Supervisor's default (bridge) network and connects out to
Rufus. A Pi on the same LAN as Rufus needs nothing else.

A Pi that reaches Rufus only over Tailscale (such as `parents-pi`) needs the
[Tailscale app][tailscale] with **`userspace_networking: false`**. With the
default `true`, Tailscale creates no network interface, and other apps have no
route to the tailnet. With `false`, the Tailscale app (which runs on the host
network) creates `tailscale0` on the host and routes tailnet addresses through
it. This app's traffic leaves the Supervisor's bridge, is routed by the host
into `tailscale0`, and Docker's masquerading gives it the Pi's own tailnet
address, so Rufus sees an ordinary tailnet peer. The app therefore stays on the
bridge network; it does **not** need `host_network: true`.

- Use Rufus's Tailscale **IPv4 address** for `rufus_address`. Tailscale's
  MagicDNS resolver is not used inside apps, so `rufus` or `rufus.<tailnet>.ts.net`
  would not resolve.
- Tailscale ACLs must let the Pi reach Rufus on TCP 9273 and 9274.
- The start-up log reports whether each Rufus port is reachable. A
  `WARNING: cannot connect` line on a Tailscale-only Pi usually means
  `userspace_networking` is still `true`, or an ACL blocks the ports.

Trade-off: `host_network: true` would also reach the tailnet, but it shares the
host's whole network stack with the app, lowers its security rating, and is
not needed when the routed path above works. If it ever does not work on HAOS,
the fix is a new app release with `host_network: true`, not a user option.

## Checking that it works

In Grafana **Explore**:

- Logs (Loki data source): `{host="parents-pi"}`. Narrow it with, for example,
  `{host="parents-pi", container="homeassistant"}` or
  `{host="parents-pi", level=~"error|crit"}`.
- Heartbeat: `{host="parents-pi", syslog_identifier="homelab-log-heartbeat"}`
  shows a line every five minutes.
- Metrics (Prometheus data source): `up{job="homeassistant", host="parents-pi"}`
  is `1` when the app can read Home Assistant's metrics.

### Verifying the metrics path on a Pi

The app reads `http://supervisor/core/api/prometheus`, the Supervisor's proxy
to Home Assistant Core, with its own `SUPERVISOR_TOKEN` as a bearer token. The
Supervisor accepts that token from apps with `homeassistant_api: true` and
forwards the request to Core as the app; Core's Prometheus view only requires
an authenticated user. To check it before relying on it:

1. From the **Terminal & SSH** (or **Advanced SSH & Web Terminal**) app, which
   also has `homeassistant_api: true`, run:

   ```sh
   curl -sS -o /dev/null -w '%{http_code}\n' \
     -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
     http://supervisor/core/api/prometheus
   ```

   `200` means the proxy path works. `404` means the Prometheus integration is
   not enabled; `401` means that app lacks `homeassistant_api`.
2. Start this app with `metrics_enabled: true` and check
   `up{job="homeassistant", host="<host>"}` in Grafana. If it is `0`, set
   `log_level: debug` and read the app log for scrape errors.

## Heartbeat

Rufus raises **LogShippingStopped** when a host's
`{job="homelab-journal", host="<host>", syslog_identifier="homelab-log-heartbeat"}`
lines stop for 15 minutes. With `heartbeat_enabled`, the app prints
`homelab log pipeline heartbeat` to its own output every five minutes. Docker
writes that output to the host journal (at info priority), the app reads it
back like any other entry, and gives lines from its own container (both the
current `app_` and legacy `addon_` Supervisor naming formats)
`syslog_identifier="homelab-log-heartbeat"` and keeps them whatever
`journal_max_priority` says. So the heartbeat proves the whole path: journal,
Alloy, network, Rufus and Loki. The same text from any other container is not
treated as a heartbeat.

Rufus's alert only covers hosts it knows; the monitoring configuration must
list these Pis for the alert to fire for them.

## Security

- The image is the official `grafana/alloy` image, pinned by version and
  digest, plus `jq`.
- The start script runs as root only to validate options, write the TLS
  material and find the journal's group. Alloy then runs as the `alloy` user
  with only the journal's group, no capabilities (empty bounding set) and
  `no_new_privs`, under its own AppArmor child profile in enforce mode, which
  denies it the options file.
- The app requests `journald` (read-only journal), `homeassistant_api` (for
  metrics) and an in-memory `/tmp`. It requests no ports, host network,
  Supervisor API role, devices, extra capabilities or `full_access`.
- Alloy's debug UI listens on `127.0.0.1:12345` inside the container only; it
  is not reachable from the network.
- Logs are sent as written and can contain secrets printed by Home Assistant
  or other apps; anyone with Grafana access can read them.

## Updates

The app version follows Grafana Alloy releases:

1. Dependabot opens a pull request when a new `grafana/alloy` image is
   released, updating its tag and digest together. Nothing merges
   automatically.
2. After you merge it, the Release workflow builds the image for aarch64 and
   amd64, publishes it to `ghcr.io/garath/ha-alloy`, and only then raises the
   app version by the size of the Alloy update (major, minor or patch) and
   adds a changelog entry. While the app is below 1.0.0, a major Alloy update
   raises the minor version.
3. Home Assistant offers the update; with **Auto update** on, it installs it.

Each image build also installs the latest Ubuntu security updates for the
packages in the image. To pick these up without an Alloy release, run the
Release workflow by hand with **bump: patch**.

[alloy]: https://grafana.com/docs/alloy/latest/
[prometheus]: https://www.home-assistant.io/integrations/prometheus/
[tailscale]: https://github.com/hassio-addons/addon-tailscale
