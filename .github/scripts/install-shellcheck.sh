#!/usr/bin/env bash
#
# Installs the exact shellcheck release the lint baseline was recorded with.
#
# Different shellcheck versions report different warnings, so the count in
# tests/baseline/shellcheck-warnings.count only means something for the
# version in tests/baseline/shellcheck.version. CI must use that version.
#
# The archive is checked against a pinned SHA-256 before anything is run.
# To move to a new version: update shellcheck.version, re-record the count,
# and replace the four checksums below from the release's asset digests.
#
# Usage: .github/scripts/install-shellcheck.sh <install dir>

set -euo pipefail

dest="${1:?usage: install-shellcheck.sh <install dir>}"
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
version=$(tr -d '[:space:]' < "$root/tests/baseline/shellcheck.version")

if [[ "$version" != "0.11.0" ]]; then
    echo "install-shellcheck: checksums in this script are for 0.11.0, but the baseline wants $version" >&2
    exit 1
fi

case "$(uname -s).$(uname -m)" in
    Linux.x86_64)   asset="linux.x86_64";   sum="8c3be12b05d5c177a04c29e3c78ce89ac86f1595681cab149b65b97c4e227198" ;;
    Linux.aarch64)  asset="linux.aarch64";  sum="12b331c1d2db6b9eb13cfca64306b1b157a86eb69db83023e261eaa7e7c14588" ;;
    Darwin.arm64)   asset="darwin.aarch64"; sum="56affdd8de5527894dca6dc3d7e0a99a873b0f004d7aabc30ae407d3f48b0a79" ;;
    Darwin.x86_64)  asset="darwin.x86_64";  sum="3c89db4edcab7cf1c27bff178882e0f6f27f7afdf54e859fa041fca10febe4c6" ;;
    *) echo "install-shellcheck: no pinned build for $(uname -s) $(uname -m)" >&2; exit 1 ;;
esac

archive="shellcheck-v${version}.${asset}.tar.xz"
url="https://github.com/koalaman/shellcheck/releases/download/v${version}/${archive}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

curl --fail --silent --show-error --location --retry 3 --output "$work/$archive" "$url"

if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum "$work/$archive" | awk '{print $1}')
else
    actual=$(shasum -a 256 "$work/$archive" | awk '{print $1}')
fi
if [[ "$actual" != "$sum" ]]; then
    echo "install-shellcheck: checksum mismatch for $archive" >&2
    echo "  expected $sum" >&2
    echo "  actual   $actual" >&2
    exit 1
fi

tar -xJf "$work/$archive" -C "$work"
mkdir -p "$dest"
install -m 0755 "$work/shellcheck-v${version}/shellcheck" "$dest/shellcheck"
"$dest/shellcheck" --version | sed -n '2p'
