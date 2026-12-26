#!/usr/bin/env bash
# Render the app configuration from sample options and validate it with
# `alloy validate`, inside the app image (HA_ALLOY_MODE=check). Also checks
# that invalid options fail with a clear message, that certificate and key
# contents are never printed, and that the fixed Alloy files are formatted.
#
# Usage: tests/render/run.sh [image]   (default: ha-alloy:test)

set -Eeuo pipefail

image=${1:-ha-alloy:test}
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tests/lib/certs.sh
source "${root}/tests/lib/certs.sh"

work="$(mktemp -d)"
trap 'docker run --rm -v "${work}:/w" --entrypoint rm "${image}" -rf /w/cases >/dev/null 2>&1 || true; rm -rf "${work}"' EXIT

make_certs "${work}/certs" ha-pi
mkdir -p "${work}/journal/0123456789abcdef0123456789abcdef"
: >"${work}/journal/0123456789abcdef0123456789abcdef/system.journal"

key_body="$(sed -n 2p "${work}/certs/client.key")"
failures=0
case_number=0

# run_case <expect: valid|invalid> <name> <expected output> <base> [--no-token] [python statements...]
run_case() {
    local expect=$1 name=$2 expected=$3 base=$4
    shift 4
    local token=(-e SUPERVISOR_TOKEN=test-token)
    if [[ ${1:-} == --no-token ]]; then
        token=()
        shift
    fi
    case_number=$((case_number + 1))
    local dir="${work}/cases/${case_number}"
    mkdir -p "${dir}/data"
    make_options "${base}" "${work}/certs" "$@" >"${dir}/data/options.json"

    local output status=0
    output="$(docker run --rm --hostname e2e-ha-alloy "${token[@]}" -e HA_ALLOY_MODE=check \
        --tmpfs /tmp -v "${dir}/data:/data" -v "${work}/journal:/var/log/journal:ro" \
        "${image}" 2>&1)" || status=$?

    local problem=""
    if [[ ${expect} == valid && ${status} -ne 0 ]]; then
        problem="expected success, exit ${status}"
    elif [[ ${expect} == invalid && ${status} -eq 0 ]]; then
        problem="expected failure, exit 0"
    elif [[ ${output} != *"${expected}"* ]]; then
        problem="output lacks: ${expected}"
    elif [[ ${output} == *"PRIVATE KEY"* || ${output} == *"BEGIN CERTIFICATE"* || ${output} == *"${key_body}"* ]]; then
        problem="output contains certificate or key material"
    fi
    if [[ -n ${problem} ]]; then
        failures=$((failures + 1))
        printf 'FAIL  %s: %s\n' "${name}" "${problem}"
        printf '%s\n' "${output}" | sed 's/^/      /'
    else
        printf 'ok    %s\n' "${name}"
    fi
}

valid() { run_case valid "$@"; }
invalid() { run_case invalid "$@"; }

logs_and_metrics="${root}/tests/render/options/logs-and-metrics.json"
logs_only="${root}/tests/render/options/logs-only.json"

valid "logs and metrics sample" "Configuration is valid (metrics_enabled=true)" "${logs_and_metrics}"
valid "logs only sample (no token)" "Configuration is valid (metrics_enabled=false)" "${logs_only}" --no-token
valid "PEM pasted on one line" "Configuration is valid" "${logs_and_metrics}" \
    'o["client_key"] = " ".join(o["client_key"].split())' \
    'o["ca_certificate"] = " ".join(o["ca_certificate"].split())'
valid "PEM with literal \\n" "Configuration is valid" "${logs_and_metrics}" \
    'o["client_certificate"] = o["client_certificate"].replace("\n", "\\n")'
valid "DNS name for receiver_address" "Configuration is valid" "${logs_and_metrics}" 'o["receiver_address"] = "ingest.example.net"'
valid "CN differs from host (warning only)" "differs from the host option" "${logs_and_metrics}" 'o["host"] = "other-pi"'

invalid "missing host" "Option 'host' is required" "${logs_and_metrics}" 'del o["host"]'
invalid "uppercase host" "Option 'host' must be" "${logs_and_metrics}" 'o["host"] = "HA-Pi"'
invalid "host with quote" "Option 'host' must be" "${logs_and_metrics}" 'o["host"] = "pi\"}"'
invalid "missing receiver_address" "Option 'receiver_address' is required" "${logs_and_metrics}" 'del o["receiver_address"]'
invalid "receiver_address with scheme" "Option 'receiver_address' must be" "${logs_and_metrics}" 'o["receiver_address"] = "https://192.0.2.17"'
invalid "receiver_address with port" "Option 'receiver_address' must be" "${logs_and_metrics}" 'o["receiver_address"] = "192.0.2.17:9274"'
invalid "receiver_address out of range" "Option 'receiver_address' must be" "${logs_and_metrics}" 'o["receiver_address"] = "192.0.2.256"'
invalid "missing server_name" "Option 'server_name' is required" "${logs_and_metrics}" 'del o["server_name"]'
invalid "server_name with space" "Option 'server_name' must be" "${logs_and_metrics}" 'o["server_name"] = "monitoring server"'
invalid "port zero" "Option 'loki_port' must be" "${logs_and_metrics}" 'o["loki_port"] = 0'
invalid "priority 8" "Option 'journal_max_priority' must be" "${logs_and_metrics}" 'o["journal_max_priority"] = 8'
invalid "scrape_interval 5s" "between 10s and 1h" "${logs_and_metrics}" 'o["scrape_interval"] = "5s"'
invalid "scrape_interval text" "Option 'scrape_interval' must be" "${logs_and_metrics}" 'o["scrape_interval"] = "1 minute"'
invalid "log_level trace" "Option 'log_level' must be" "${logs_and_metrics}" 'o["log_level"] = "trace"'
invalid "metrics without SUPERVISOR_TOKEN" "SUPERVISOR_TOKEN is not set" "${logs_and_metrics}" --no-token
invalid "missing key" "Option 'client_key' is required" "${logs_and_metrics}" 'del o["client_key"]'
invalid "CA is not a certificate" "Option 'ca_certificate' is not a PEM certificate" "${logs_and_metrics}" 'o["ca_certificate"] = "not a certificate"'
invalid "key from another certificate" "does not belong to 'client_certificate'" "${logs_and_metrics}" \
    "o['client_key'] = open('${work}/certs/server.key').read()"
invalid "client signed by another CA" "is not signed by 'ca_certificate'" "${logs_and_metrics}" \
    "o['client_certificate'] = open('${work}/certs/other-client.crt').read()" \
    "o['client_key'] = open('${work}/certs/other-client.key').read()"
invalid "certificate without clientAuth" "TLS client authentication" "${logs_and_metrics}" \
    "o['client_certificate'] = open('${work}/certs/server-only.crt').read()" \
    "o['client_key'] = open('${work}/certs/server-only.key').read()"

# The fixed configuration files must be formatted the way `alloy fmt` wants.
for file in journal.alloy metrics.alloy; do
    if docker run --rm --entrypoint /usr/bin/alloy "${image}" fmt --test "/etc/ha-alloy/${file}" >/dev/null 2>&1; then
        printf 'ok    alloy fmt %s\n' "${file}"
    else
        failures=$((failures + 1))
        printf 'FAIL  alloy fmt %s\n' "${file}"
        docker run --rm --entrypoint /usr/bin/alloy "${image}" fmt "/etc/ha-alloy/${file}" | diff "${root}/ha_alloy/rootfs/etc/ha-alloy/${file}" - || true
    fi
done

if ((failures > 0)); then
    printf '%d check(s) failed.\n' "${failures}"
    exit 1
fi
printf 'All render checks passed.\n'
