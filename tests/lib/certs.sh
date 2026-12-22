#!/usr/bin/env bash
# Throwaway test certificates, shaped like Rufus's private CA:
#   ca.crt/ca.key                          test CA
#   server.crt/server.key                  Rufus receiver, DNS:monitoring.rufus.internal
#   client.crt/client.key                  app client, CN=<cn>, extendedKeyUsage=clientAuth
#   other-ca.crt, other-client.crt/.key    signed by an unrelated CA
#   server-only.crt/.key                   signed by the test CA, serverAuth only
# Usage: make_certs <directory> <client CN>

make_certs() {
    local dir=$1 cn=$2
    mkdir -p "${dir}"
    (
        cd "${dir}" || exit 1
        new_key() { openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1" 2>/dev/null; }
        new_ca() {
            new_key "$1.key"
            openssl req -x509 -new -key "$1.key" -subj "/CN=$2" -days 2 -out "$1.crt" \
                -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign 2>/dev/null
        }
        sign() { # name ca subject extension...
            local name=$1 ca=$2 subject=$3
            shift 3
            new_key "${name}.key"
            openssl req -new -key "${name}.key" -subj "${subject}" -out "${name}.csr" 2>/dev/null
            printf '%s\n' "$@" >"${name}.ext"
            openssl x509 -req -in "${name}.csr" -CA "${ca}.crt" -CAkey "${ca}.key" -CAcreateserial \
                -days 2 -extfile "${name}.ext" -out "${name}.crt" 2>/dev/null
            rm -f "${name}.csr" "${name}.ext"
        }
        new_ca ca "ha-alloy test CA"
        new_ca other-ca "unrelated test CA"
        sign server ca "/CN=monitoring.rufus.internal" \
            "subjectAltName=DNS:monitoring.rufus.internal" "extendedKeyUsage=serverAuth" "keyUsage=critical,digitalSignature"
        sign client ca "/CN=${cn}" "extendedKeyUsage=clientAuth" "keyUsage=critical,digitalSignature"
        sign other-client other-ca "/CN=${cn}" "extendedKeyUsage=clientAuth" "keyUsage=critical,digitalSignature"
        sign server-only ca "/CN=${cn}" "extendedKeyUsage=serverAuth" "keyUsage=critical,digitalSignature"
        chmod 0644 ./*.crt ./*.key
    )
}

# Print options JSON: <base options file> <certificate directory> [python statements]
# The statements edit the dict `o`, for example: 'o["host"] = "Bad"'.
make_options() {
    python3 - "$@" <<'EOF'
import json, sys
base, certs = sys.argv[1], sys.argv[2]
with open(base) as f:
    o = json.load(f)
def pem(name):
    with open(f"{certs}/{name}") as f:
        return f.read()
o["ca_certificate"] = pem("ca.crt")
o["client_certificate"] = pem("client.crt")
o["client_key"] = pem("client.key")
for statement in sys.argv[3:]:
    exec(statement)
json.dump(o, sys.stdout, indent=2)
EOF
}
