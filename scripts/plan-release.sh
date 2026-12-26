#!/usr/bin/env bash
# Decide which app version the release workflow publishes.
#
# Usage: scripts/plan-release.sh <previous commit or empty> <auto|none|patch|minor|major>
#
# auto (push to main): if the Grafana Alloy version in ha_alloy/Dockerfile
# changed since <previous commit> and the app version did not, bump the app
# version by the same size as the Alloy update (major, minor or patch). While
# the app version is 0.x, a major Alloy update is a minor app update.
# none/patch/minor/major (manual run): bump by that much, or not at all; a
# manual "major" bump from 0.x releases 1.0.0.
#
# Prints GitHub Actions outputs: version, current, alloy, commit (true when
# config.yaml must be bumped to the new version after publishing).

set -Eeuo pipefail

previous=${1:-}
bump=${2:-auto}

app_version() { sed -nE 's/^version: "?([0-9]+\.[0-9]+\.[0-9]+)"?[[:space:]]*$/\1/p'; }
alloy_version() { sed -nE 's#^FROM grafana/alloy:v([0-9]+\.[0-9]+\.[0-9]+)@sha256:[0-9a-f]{64}[[:space:]]*$#\1#p'; }

current="$(app_version <ha_alloy/config.yaml)"
alloy="$(alloy_version <ha_alloy/Dockerfile)"
[[ -n ${current} ]] || { echo "Cannot read a MAJOR.MINOR.PATCH version from ha_alloy/config.yaml." >&2; exit 1; }
[[ -n ${alloy} ]] || { echo "Cannot read a pinned grafana/alloy:vX.Y.Z@sha256 image from ha_alloy/Dockerfile." >&2; exit 1; }

kind=none
reason=manual
case ${bump} in
auto)
    if [[ -n ${previous} && ! ${previous} =~ ^0+$ ]] && git cat-file -e "${previous}^{commit}" 2>/dev/null; then
        previous_alloy="$(git show "${previous}:ha_alloy/Dockerfile" 2>/dev/null | alloy_version || true)"
        previous_app="$(git show "${previous}:ha_alloy/config.yaml" 2>/dev/null | app_version || true)"
        if [[ -n ${previous_alloy} && ${previous_alloy} != "${alloy}" && ${previous_app} == "${current}" ]]; then
            IFS=. read -r old_major old_minor _ <<<"${previous_alloy}"
            IFS=. read -r new_major new_minor _ <<<"${alloy}"
            if [[ ${old_major} != "${new_major}" ]]; then
                kind="major"
            elif [[ ${old_minor} != "${new_minor}" ]]; then
                kind="minor"
            else
                kind="patch"
            fi
            reason=alloy
            echo "Grafana Alloy ${previous_alloy} -> ${alloy}: ${kind} app update." >&2
        fi
    fi
    ;;
none | patch | minor | major) kind=${bump} ;;
*) echo "Unknown bump '${bump}'." >&2; exit 1 ;;
esac

IFS=. read -r major minor patch <<<"${current}"
# Before 1.0.0, semver puts breaking changes in the minor version, so a major
# Alloy update raises the app's minor version. Only a manual "major" bump
# leaves 0.x.
if [[ ${major} == 0 && ${kind} == major && ${reason} == alloy ]]; then
    kind=minor
    echo "App version ${current} is below 1.0.0: minor app update instead." >&2
fi
case ${kind} in
major) version="$((major + 1)).0.0" ;;
minor) version="${major}.$((minor + 1)).0" ;;
patch) version="${major}.${minor}.$((patch + 1))" ;;
none) version=${current} ;;
esac

echo "version=${version}"
echo "current=${current}"
echo "alloy=${alloy}"
echo "reason=${reason}"
echo "commit=$([[ ${version} != "${current}" ]] && echo true || echo false)"
