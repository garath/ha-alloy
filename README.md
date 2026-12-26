# Grafana Alloy for Home Assistant OS

A Home Assistant OS app ("add-on") that runs [Grafana Alloy][alloy] to send
the host journal to Loki and Home Assistant's Prometheus metrics to
Prometheus remote write, over mutual TLS. Set the receiver address, TLS
server name, and client credentials for your own monitoring server.

[![Add repository to Home Assistant][repo-badge]][repo-link]

User documentation: [`ha_alloy/DOCS.md`](ha_alloy/DOCS.md).

## Layout

| Path | Contents |
| --- | --- |
| `repository.yaml` | Home Assistant app repository metadata |
| `ha_alloy/config.yaml` | App metadata, privileges, options and schema |
| `ha_alloy/Dockerfile` | `grafana/alloy`, pinned by version and digest, plus `jq` |
| `ha_alloy/rootfs/usr/local/bin/ha-alloy-start` | Start script: validates options, writes TLS material to tmpfs, drops privileges |
| `ha_alloy/rootfs/etc/ha-alloy/*.alloy` | Fixed Alloy configuration (journal; metrics loaded only when enabled) |
| `ha_alloy/apparmor.txt` | AppArmor profile (enforce mode) |
| `ha_alloy/DOCS.md`, `CHANGELOG.md`, `translations/` | Shown in Home Assistant |
| `tests/render/` | Renders and validates the configuration from sample options |
| `tests/e2e/` | End-to-end test over mTLS with throwaway certificates |
| `scripts/` | Release planning and version bump |

## Tests

Both tests need Docker, Python 3 and OpenSSL.

```sh
docker build -t ha-alloy:test --build-arg BUILD_ARCH=amd64 --build-arg BUILD_VERSION=dev ha_alloy
tests/render/run.sh ha-alloy:test
tests/e2e/run.sh ha-alloy:test
```

- **Render** runs the start script in check mode for the sample options in
  `tests/render/options/` (and variants), then `alloy validate` on the
  resulting configuration. It also checks that invalid options fail with a
  clear message, that certificate and key text is never printed, and that the
  fixed `.alloy` files pass `alloy fmt --test`.
- **End to end** writes sample entries into a real journal file, starts a
  test Alloy instance with mTLS receivers in front of Loki and
  Prometheus, and a stand-in for the Supervisor's Core proxy. It checks the
  labels, the priority filter, the heartbeat, the metrics, that Alloy runs
  without root or capabilities with `no_new_privs`, and that it listens on
  loopback only. With `HA_ALLOY_APPARMOR=1` (as in CI) it loads
  `ha_alloy/apparmor.txt`, runs the app confined by it, and fails on any
  AppArmor denial.

CI (`.github/workflows/ci.yml`) runs both on amd64 and aarch64, plus the
Home Assistant app linter, `shellcheck`, `alloy fmt --test` and an AppArmor
profile compile.

## Updates

Everything in the image has an update source:

- **Grafana Alloy** (the base image) is pinned by tag and digest. Dependabot
  opens a pull request for each release; review and merge it yourself (there
  is no auto-merge).
- **Ubuntu packages** in the base image, and **jq**, come from the Ubuntu
  archive. Every image build runs `apt-get upgrade`, so each release carries
  the current security updates. To refresh them between Alloy releases, run
  the Release workflow by hand with `bump: patch`.
- **GitHub Actions** and the **test images** are pinned by commit SHA and
  digest, and updated by Dependabot.

App releases follow [Semantic Versioning (SemVer)](https://semver.org/).
While the app is in `0.x`, minor releases may include breaking changes.

When an Alloy update merges, the Release workflow
(`.github/workflows/release.yml`) builds and pushes the multi-arch image to
`ghcr.io/garath/ha-alloy:<version>` first, then raises `version` in
`ha_alloy/config.yaml` by the size of the Alloy update and adds a changelog
entry. The app is versioned 0.x for now, so a major Alloy update raises the
minor version; run the workflow by hand with `bump: major` to release 1.0.0.
For other changes, bump `version` and the changelog in the same commit;
the workflow publishes any version whose image does not exist yet, and never
overwrites a published tag.

### Enabling publishing

Publishing is off until it is enabled:

1. Set the repository variable `PUBLISH_IMAGES` to `true`
   (**Settings → Secrets and variables → Actions → Variables**).
2. Run the Release workflow with `bump: none` to publish the current version.
3. Make the `ha-alloy` package public in its GitHub package settings (GHCR
   creates new packages as private, and Home Assistant cannot pull private
   images).

The bump commit is pushed to `main` by `github-actions[bot]`; if `main` is
later protected, allow that or the bump job fails.

## Acknowledgements

This app's code is original, but its design draws on these projects:

- [TBording/haos-alloy][tbording] (Apache-2.0): hardening with `setpriv` and
  the journal's group, digest pinning, explicit journal path.
- [K-4U/ha-addon-alloy][k4u] (MIT): client-certificate options, host option,
  version bumps matched to the size of the Alloy update.
- [conallob/hassio-addons][conallob] `alloy/` (BSD-3-Clause): scraping Home
  Assistant metrics through the Supervisor's Core proxy.
- [chainringlabs/ha-alloy][chainring] (MIT): option validation, app version
  kept in step with Alloy.

## License

[MIT](LICENSE).

[alloy]: https://grafana.com/docs/alloy/latest/
[repo-badge]: https://my.home-assistant.io/badges/supervisor_add_addon_repository.svg
[repo-link]: https://my.home-assistant.io/redirect/supervisor_add_addon_repository/?repository_url=https%3A%2F%2Fgithub.com%2Fgarath%2Fha-alloy
[tbording]: https://github.com/TBording/haos-alloy
[k4u]: https://github.com/K-4U/ha-addon-alloy
[conallob]: https://github.com/conallob/hassio-addons/tree/main/alloy
[chainring]: https://github.com/chainringlabs/ha-alloy
