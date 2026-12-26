# Changelog

## 0.2.0

- Configure your own monitoring destination with `receiver_address` and an
  explicit `server_name`. Existing installations must set both when upgrading;
  see **Upgrading from 0.1.x to 0.2.0** in the documentation.

## 0.1.0

- First release, with Grafana Alloy v1.23.0: host journal to Loki and Home
  Assistant metrics to Prometheus remote write, both over mutual TLS, with a
  log pipeline heartbeat.
