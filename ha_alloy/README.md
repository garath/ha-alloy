# Grafana Alloy

Ships the Home Assistant OS host journal to Loki and Home Assistant's
Prometheus metrics to Prometheus remote write, over mutual TLS, with
[Grafana Alloy](https://grafana.com/docs/alloy/latest/).

Runs unprivileged under a custom AppArmor profile, needs no ports, and reads
metrics through the Supervisor's proxy to Home Assistant Core without a
long-lived access token. See the **Documentation** tab.
