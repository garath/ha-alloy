# Grafana Alloy

This app runs [Grafana Alloy][alloy] on Home Assistant OS. It sends:

- the **host journal** (Home Assistant Core, the Supervisor, apps and the
  operating system) to a Loki push endpoint, and
- **Home Assistant's Prometheus metrics** to a Prometheus remote-write
  endpoint,

both over mutual TLS (mTLS). The app only makes outgoing connections; it
publishes no ports.

## Installation

1. In Home Assistant, go to **Settings → Apps → App store**, open the menu
   (⋮) → **Repositories**, and add `https://github.com/garath/ha-alloy`.
2. Install **Grafana Alloy**.
3. Configure your monitoring server to accept mTLS on the Loki push and
   Prometheus remote-write endpoints listed below. For example, run Alloy on
   that server with [`loki.source.api`][loki-receiver] and
   [`prometheus.receive_http`][metrics-receiver], require
   and verify client certificates on both, then forward to Loki and Prometheus.
   With metrics disabled, only the Loki endpoint is needed.
4. Fill in the app options, including the certificates, and save. For metrics,
   enable Home Assistant's [Prometheus integration][prometheus]
   (`prometheus:` in `configuration.yaml`). Its `filter:` decides which
   entities are exported; this app does not filter.
5. Start the app and read its **Log** tab. A good start looks like:

   ```text
   [ha-alloy] Client certificate CN=ha-pi, valid until ...
   [ha-alloy] Reading the journal in /var/log/journal with group ID ...
   [ha-alloy] Receiver is reachable at 192.0.2.17:9274.
   [ha-alloy] Receiver is reachable at 192.0.2.17:9273.
   [ha-alloy] Sending logs to https://192.0.2.17:9274/loki/api/v1/push as host=ha-pi (journal priority 0-5).
   ```

   If an option is wrong, the app stops with a message naming it.

## Options

| Option | Default | Description |
| --- | --- | --- |
| `host` | (required) | Value of the `host` label on every log line and metric, such as `ha-pi`. Lowercase letters, digits and inner hyphens. Should match the client certificate's CN; the app warns if it does not. |
| `receiver_address` | (required) | IPv4 address or DNS name shared by the log and metrics receivers, without a scheme or port. |
| `server_name` | (required) | DNS name covered by both receivers' TLS certificates, such as `monitoring.example.net`. The app verifies certificates against this name, not against `receiver_address`. Set it even if it matches the address. |
| `loki_port` | `9274` | Port of the Loki push receiver (`https://<receiver_address>:<loki_port>/loki/api/v1/push`). |
| `prometheus_port` | `9273` | Port of the Prometheus remote-write receiver (`https://<receiver_address>:<prometheus_port>/api/v1/metrics/write`). |
| `ca_certificate` | (required) | PEM certificate of the trusted CA, or several CA certificates one after another. Used to verify the server and client certificates. |
| `client_certificate` | (required) | PEM client certificate for this Home Assistant host, signed by a CA in `ca_certificate`, with `extendedKeyUsage=clientAuth`. |
| `client_key` | (required) | PEM private key of the client certificate, unencrypted. Shown masked in the UI. |
| `journal_max_priority` | `5` | Send journal entries with this priority or more severe: 0 emerg, 1 alert, 2 crit, 3 error, 4 warning, 5 notice, 6 info, 7 debug. |
| `metrics_enabled` | `true` | Send Home Assistant's Prometheus metrics. Set to `false` to send logs only, for example if Prometheus already scrapes this host directly. |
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

Issue one client certificate per Home Assistant host with `CN=<host>` and
`extendedKeyUsage=clientAuth`. Configure the receiver to trust the CA that
issued the client certificates. If the server and client certificates use
different CAs, include both in `ca_certificate`. Use a CA restricted to
`clientAuth` for the clients if it should not be trusted to issue server
certificates. The app checks at start that the key matches the client
certificate, that it chains to a trusted CA, and that it is currently valid
for TLS client authentication. It warns 30 days before expiry and never logs
certificate or key contents.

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
      "host": "ha-pi",
      "receiver_address": "192.0.2.17",
      "server_name": "monitoring.example.net",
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

Ansible or other provisioning tools can use this API to set per-host options
and renew certificates. Restart the app when the options change, and keep
certificate and key values out of automation logs.

## Network and Tailscale

The app runs on the Supervisor's default (bridge) network and makes outbound
connections. If the receiver is reachable on the LAN, no Tailscale setup is
needed.

A Home Assistant host that reaches its receiver only over Tailscale needs the
[Tailscale app][tailscale] with **`userspace_networking: false`**, its current
default (older installations may still have `true` saved). With `true`,
Tailscale creates no network interface, and other apps have no route to the
tailnet. With `false`, the Tailscale app (which runs on the host
network) creates `tailscale0` on the host and routes tailnet addresses through
it. This app's traffic leaves the Supervisor's bridge, is routed by the host
into `tailscale0`, and Docker's masquerading gives it the host's tailnet
address. The app stays on the bridge network; it does **not** need
`host_network: true`.

- Use the receiver's Tailscale **IPv4 address** for `receiver_address` if
  MagicDNS names don't resolve from the app. Keep `server_name` set to the name
  in the TLS certificate.
- Allow this Home Assistant host to connect to the configured TCP receiver
  ports in your tailnet policy (by default, 9274 for logs and 9273 for metrics).
- If the start-up log says `WARNING: cannot connect`, check the configured
  address and ports, Tailscale's `userspace_networking` setting, and tailnet
  access rules.

Trade-off: `host_network: true` would also reach the tailnet, but it shares the
host's whole network stack with the app, lowers its security rating, and is
not needed when the routed path above works. If it ever does not work on HAOS,
the fix is a new app release with `host_network: true`, not a user option.

## Checking that it works

In Grafana **Explore**:

- Logs (Loki data source): `{host="ha-pi"}`. Narrow it with, for example,
  `{host="ha-pi", container="homeassistant"}` or
  `{host="ha-pi", level=~"error|crit"}`.
- Heartbeat: `{host="ha-pi", syslog_identifier="homelab-log-heartbeat"}`
  shows a line every five minutes.
- Metrics (Prometheus data source): `up{job="homeassistant", host="ha-pi"}`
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

With `heartbeat_enabled`, the app prints
`homelab log pipeline heartbeat` to its own output every five minutes. Docker
writes that output to the host journal (at info priority), the app reads it
back like any other entry, and gives lines from its own container (both the
current `app_` and legacy `addon_` Supervisor naming formats)
`syslog_identifier="homelab-log-heartbeat"` and keeps them whatever
`journal_max_priority` says. This checks the path from the journal through
Alloy to Loki. The same text from any other container is not treated as a
heartbeat.

To alert on missing logs, configure a Loki alert per expected host. For
example, alert when this LogQL query returns `1`:

```logql
absent_over_time({job="homelab-journal", host="ha-pi", syslog_identifier="homelab-log-heartbeat"}[15m])
```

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

### Upgrading from 0.1.x to 0.2.0

This is a manual upgrade because the configuration changes. Note your
existing receiver address and the DNS name on its TLS certificate. If metrics
are enabled, make sure they are reaching the receiver before stopping the old
app: the upgrade starts a new remote-write queue and does not replay unsent
metrics in the old queue.

Stop the app and update it. In **Configuration**, enter the existing address
as `receiver_address` (shown as **Receiver address**) and explicitly set
`server_name` to the certificate's DNS name, even if you used the previous
default. Remove the old address key if it still appears in the YAML editor.
Update any Supervisor API or Ansible option payloads to use
`receiver_address` too. Save, start the app, and confirm that logs and any
enabled metrics arrive.

### Release process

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
[loki-receiver]: https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.api/
[metrics-receiver]: https://grafana.com/docs/alloy/latest/reference/components/prometheus/prometheus.receive_http/
[prometheus]: https://www.home-assistant.io/integrations/prometheus/
[tailscale]: https://github.com/hassio-addons/addon-tailscale
