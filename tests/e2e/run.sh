#!/usr/bin/env bash
# End-to-end test: the app reads sample entries from a real journal file and
# sends them, with Home Assistant metrics from a fake Supervisor proxy, over
# mutual TLS to a test receiver, which forwards to a local Loki and
# Prometheus. Then checks labels, filtering, the heartbeat, metrics, and that
# Alloy runs unprivileged and listens on loopback only, and that the app stops
# cleanly.
#
# Usage: tests/e2e/run.sh [image]   (default: ha-alloy:test)
# Set HA_ALLOY_APPARMOR=1 to load ha_alloy/apparmor.txt (needs sudo and an
# AppArmor-enabled kernel) and run the app confined by it.

set -Eeuo pipefail

image=${1:-ha-alloy:test}
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
e2e="${root}/tests/e2e"
# shellcheck source=tests/lib/certs.sh
source "${root}/tests/lib/certs.sh"

readonly HOST=e2e-pi
readonly JOURNAL_GID=190
readonly MACHINE_ID=0123456789abcdef0123456789abcdef
readonly APP_CONTAINER=app_e2e_ha_alloy
readonly LEGACY_CONTAINER=addon_e2e_ha_alloy

work="$(mktemp -d)"
export E2E_WORK="${work}" HA_ALLOY_IMAGE="${image}"
compose=(docker compose -f "${e2e}/compose.yaml")
if [[ ${HA_ALLOY_APPARMOR:-0} == 1 ]]; then
    sudo apparmor_parser -r -W "${root}/ha_alloy/apparmor.txt"
    compose+=(-f "${e2e}/compose.apparmor.yaml")
fi

cleanup() {
    local status=$?
    if ((status != 0)); then
        echo "--- container logs ---"
        "${compose[@]}" logs --no-color --tail=100 || true
    fi
    "${compose[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
    docker run --rm -v "${work}:/w" --entrypoint rm "${image}" -rf /w/data /w/journal >/dev/null 2>&1 || true
    rm -rf "${work}"
}
trap cleanup EXIT

failures=0
check() { # description, then a command that succeeds when the check passes
    local description=$1
    shift
    if "$@"; then
        printf 'ok    %s\n' "${description}"
    else
        failures=$((failures + 1))
        printf 'FAIL  %s\n' "${description}"
    fi
}

# --------------------------------------------------- certificates, options

make_certs "${work}/certs" "${HOST}"
mkdir -p "${work}/data"
make_options "${root}/tests/render/options/logs-and-metrics.json" "${work}/certs" \
    "o['host'] = '${HOST}'" \
    'o["receiver_address"] = "receiver"' \
    'o["scrape_interval"] = "10s"' >"${work}/data/options.json"

# ------------------------------------------------------------ the journal

# Journal export format; systemd-journal-remote turns it into a journal file.
python3 - "${work}/entries.export" <<'EOF'
import secrets, sys, time
now = int(time.time() * 1_000_000) - 60_000_000
boot = secrets.token_hex(16)
entries = [
    # priority, identifier, unit, container, message
    ("3", "hassio_supervisor", "docker.service", "hassio_supervisor", "e2e error from the supervisor"),
    ("5", "dockerd", "docker.service", None, "e2e notice from docker"),
    ("6", "systemd", "init.scope", None, "e2e info that must be dropped"),
    ("6", "app_e2e_ha_alloy", "docker.service", "app_e2e_ha_alloy", "homelab log pipeline heartbeat"),
    ("6", "addon_e2e_ha_alloy", "docker.service", "addon_e2e_ha_alloy", "homelab log pipeline heartbeat"),
    ("6", "addon_other", "docker.service", "addon_other", "homelab log pipeline heartbeat"),
    ("6", "app_other", "docker.service", "app_other", "homelab log pipeline heartbeat"),
]
with open(sys.argv[1], "w") as f:
    for i, (priority, identifier, unit, container, message) in enumerate(entries):
        f.write(f"__REALTIME_TIMESTAMP={now + i * 1000}\n__MONOTONIC_TIMESTAMP={1_000_000 + i * 1000}\n")
        f.write(f"_BOOT_ID={boot}\nPRIORITY={priority}\nSYSLOG_IDENTIFIER={identifier}\n_SYSTEMD_UNIT={unit}\n")
        if container:
            f.write(f"CONTAINER_NAME={container}\n")
        f.write(f"MESSAGE={message}\n\n")
EOF
docker run --rm -v "${work}:/w" --entrypoint bash "${image}" -c "
    set -e
    apt-get update -qq >/dev/null && apt-get install -y -qq systemd-journal-remote >/dev/null
    mkdir -p /w/journal/${MACHINE_ID}
    /usr/lib/systemd/systemd-journal-remote -o /w/journal/${MACHINE_ID}/system.journal /w/entries.export
    chown -R 0:${JOURNAL_GID} /w/journal
    chmod 2750 /w/journal /w/journal/${MACHINE_ID}
    chmod 0640 /w/journal/${MACHINE_ID}/system.journal
    chown 0:0 /w/data/options.json && chmod 0600 /w/data/options.json
" >/dev/null

# ------------------------------------------------------------------- run

"${compose[@]}" up -d --quiet-pull

loki_query() {
    curl -fsSG http://127.0.0.1:3100/loki/api/v1/query_range \
        --data-urlencode "query={host=\"${HOST}\"}" \
        --data-urlencode "start=$(($(date +%s) - 3600))000000000" \
        --data-urlencode limit=1000
}
prom_value() {
    curl -fsSG http://127.0.0.1:9090/api/v1/query --data-urlencode "query=$1" |
        python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else "")'
}

echo "Waiting for logs and metrics to arrive..."
logs="" up=""
for _ in $(seq 1 60); do
    logs="$(loki_query 2>/dev/null || true)"
    up="$(prom_value "up{job=\"homeassistant\",host=\"${HOST}\"}" 2>/dev/null || true)"
    if [[ ${logs} == *"${APP_CONTAINER}"* && ${logs} == *"${LEGACY_CONTAINER}"* && ${up} == 1 ]]; then
        break
    fi
    sleep 3
done
printf '%s' "${logs}" >"${work}/logs.json"
if [[ -n ${E2E_DEBUG:-} ]]; then
    python3 -c 'import json,sys; [print(s["stream"], [v[1] for v in s["values"]]) for s in json.load(open(sys.argv[1]))["data"]["result"]]' "${work}/logs.json"
fi

# ------------------------------------------------------------------ logs

has_line() { # labels as key=value..., then -- and a message; or "absent" first
    python3 - "${work}/logs.json" "$@" <<'EOF'
import json, sys
path, args = sys.argv[1], sys.argv[2:]
absent = args[0] == "absent"
if absent:
    args = args[1:]
split = args.index("--")
labels = dict(a.split("=", 1) for a in args[:split])
message = args[split + 1]
try:
    with open(path) as f:
        streams = json.load(f)["data"]["result"]
except Exception:
    streams = []
found = any(
    all(s["stream"].get(k) == v for k, v in labels.items()) and any(message == line for _, line in s["values"])
    for s in streams
)
sys.exit(0 if found != absent else 1)
EOF
}

check "error entry with container, unit, level and job labels" has_line \
    job=homelab-journal host="${HOST}" container=hassio_supervisor unit=docker.service \
    syslog_identifier=hassio_supervisor level=error -- "e2e error from the supervisor"
check "notice entry kept (priority 5)" has_line host="${HOST}" syslog_identifier=dockerd level=notice -- "e2e notice from docker"
check "info entry dropped (priority 6)" has_line absent host="${HOST}" -- "e2e info that must be dropped"
check "own heartbeat carries the alert label" has_line \
    job=homelab-journal host="${HOST}" syslog_identifier=homelab-log-heartbeat container="${APP_CONTAINER}" level=info \
    -- "homelab log pipeline heartbeat"
check "own heartbeat under the legacy name is still relabelled" has_line \
    job=homelab-journal host="${HOST}" syslog_identifier=homelab-log-heartbeat container="${LEGACY_CONTAINER}" level=info \
    -- "homelab log pipeline heartbeat"
check "heartbeat text from another legacy container dropped" has_line absent container=addon_other -- "homelab log pipeline heartbeat"
check "heartbeat text from another app container dropped" has_line absent container=app_other -- "homelab log pipeline heartbeat"

# --------------------------------------------------------------- metrics

check "up{job=\"homeassistant\",host=\"${HOST}\"} is 1" test "${up}" = 1
check "Home Assistant metric arrives with job and host labels" \
    test "$(prom_value "homeassistant_e2e_sample{job=\"homeassistant\",host=\"${HOST}\",entity=\"sensor.e2e\"}")" = 42

# ------------------------------------------------------ the app container

app_logs="$("${compose[@]}" logs --no-color app 2>&1)"
check "app reports the receiver reachable" grep -Fq "Receiver is reachable at receiver:9274." <<<"${app_logs}"
check "app prints its heartbeat" grep -q "homelab log pipeline heartbeat" <<<"${app_logs}"
check "app logs contain no certificate or key material" \
    bash -c '! grep -Eq "PRIVATE KEY|BEGIN CERTIFICATE|$1" <<<"$2"' _ "$(sed -n 2p "${work}/certs/client.key")" "${app_logs}"
position_saved() { # Alloy saves the journal cursor (s=...) every few seconds.
    local _
    for _ in $(seq 1 15); do
        docker run --rm -v "${work}:/w" --entrypoint grep "${image}" -rqs "s=" /w/data/alloy/loki.source.journal.host && return 0
        sleep 2
    done
    return 1
}
check "journal cursor saved under /data/alloy" position_saved

# Inspect the Alloy process with bash built-ins only (the AppArmor profile
# allows no other tools to docker exec).
alloy_status="$("${compose[@]}" exec -T app bash -c '
    for d in /proc/[0-9]*; do
        read -r comm <"$d/comm" 2>/dev/null || continue
        [[ $comm == alloy ]] || continue
        while read -r key a rest; do
            case $key in Uid:|Groups:|CapEff:|CapPrm:|CapBnd:|NoNewPrivs:) echo "$key $a $rest" ;; esac
        done <"$d/status"
        read -r attr <"$d/attr/current" 2>/dev/null || attr=unknown
        echo "AppArmor: $attr"
    done
    for table in tcp tcp6; do
        {
            read -r _
            while read -r sl local remote state rest; do
                [[ $state == 0A ]] && echo "listen${table#tcp} $local"
            done
        } </proc/net/$table
    done
' 2>&1)" || true
while IFS= read -r line; do printf '      %s\n' "${line}"; done <<<"${alloy_status}"
field() { awk -v k="$1" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' <<<"${alloy_status}"; }

check "Alloy runs as a non-root user" bash -c '[[ -n $1 && $1 != 0 ]]' _ "$(field Uid: | awk '{print $1}')"
check "Alloy has no capabilities" bash -c '[[ $1 == 0000000000000000* && $2 == 0000000000000000 ]]' _ \
    "$(field CapEff:)" "$(field CapBnd: | awk '{print $1}')"
check "Alloy has no_new_privs" test "$(field NoNewPrivs:)" = 1
check "Alloy has the journal group" bash -c '[[ " $1 " == *" $2 "* ]]' _ "$(field Groups:)" "${JOURNAL_GID}"
check "Alloy listens on loopback only" bash -c '
    lines=$(grep -E "^listen" <<<"$1") || exit 1
    ! grep -Ev "^listen [0-9A-F]{6}7F:|^listen6 00000000000000000000000001000000:" <<<"$lines"' _ "${alloy_status}"
if [[ ${HA_ALLOY_APPARMOR:-0} == 1 ]]; then
    check "Alloy is confined by ha_alloy//alloy in enforce mode" test "$(field AppArmor:)" = "ha_alloy//alloy (enforce)"
fi

# --------------------------------------------------------------- stopping

# The Supervisor stops the app with SIGTERM on every update, restart and
# reboot. Docker's init (root) must be able to forward it to Alloy (the alloy
# user); otherwise it exits at once and Alloy is killed without saving its
# journal position.
app_id="$("${compose[@]}" ps -q app)"
"${compose[@]}" stop -t 30 app >/dev/null 2>&1
exit_code="$(docker inspect -f '{{.State.ExitCode}}' "${app_id}")"
stop_logs="$(docker logs "${app_id}" 2>&1)"
check "app stops cleanly on SIGTERM (exit code ${exit_code})" bash -c '[[ $1 == 0 || $1 == 143 ]]' _ "${exit_code}"
check "Docker's init forwarded the stop signal" bash -c '! grep -q "FATAL tini" <<<"$1"' _ "${stop_logs}"
if [[ ${HA_ALLOY_APPARMOR:-0} == 1 ]]; then
    check "AppArmor denied nothing" bash -c '! sudo dmesg | grep -E "apparmor=\"DENIED\".*profile=\"ha_alloy"'
fi

if ((failures > 0)); then
    printf '%d check(s) failed.\n' "${failures}"
    exit 1
fi
printf 'All end-to-end checks passed.\n'
