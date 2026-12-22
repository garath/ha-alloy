#!/usr/bin/env bash
# Set the app version in ha_alloy/config.yaml and add a CHANGELOG entry.
# Usage: scripts/bump-version.sh <new version> <Grafana Alloy version> <alloy|manual>

set -Eeuo pipefail

version=$1
alloy=$2
reason=${3:-alloy}
[[ ${version} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && ${alloy} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
    { echo "Usage: $0 <MAJOR.MINOR.PATCH> <Alloy MAJOR.MINOR.PATCH> <alloy|manual>" >&2; exit 1; }

sed -i -E "s/^version: .*/version: \"${version}\"/" ha_alloy/config.yaml
grep -q "^version: \"${version}\"$" ha_alloy/config.yaml

if [[ ${reason} == alloy ]]; then
    change="Update Grafana Alloy to v${alloy} ([release notes](https://github.com/grafana/alloy/releases/tag/v${alloy}))."
else
    change="Rebuild with the latest Ubuntu packages (Grafana Alloy v${alloy})."
fi
entry="## ${version}

- ${change}
"
python3 - ha_alloy/CHANGELOG.md "${entry}" <<'EOF'
import sys
path, entry = sys.argv[1], sys.argv[2]
with open(path) as f:
    text = f.read()
heading = "# Changelog\n\n"
if not text.startswith(heading):
    sys.exit("CHANGELOG.md must start with '# Changelog'.")
with open(path, "w") as f:
    f.write(heading + entry + "\n" + text[len(heading):])
EOF
