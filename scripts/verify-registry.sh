#!/usr/bin/env bash
# Everything that must hold before a registry is published.
#
#   verify-registry.sh <dir> <minisign.pub> <registry.pub> <published sequence> [min days left]
#
# <dir> holds index.json, index.json.minisig, index.json.slhdsa and the
# archives. <registry.pub> is the SLH-DSA public line
# (`slh-dsa-sha2-256s:...`). Needs OpenSSL 3.5+, jq, minisign.
set -euo pipefail

die() { printf 'verify-registry: %s\n' "$*" >&2; exit 1; }
[ $# -ge 4 ] || die "verify-registry.sh <dir> <minisign.pub> <registry.pub> <published sequence> [min days]"
dir=$1 minisign_pub=$2 registry_pub=$3 published=$4 min_days=${5:-30}
index=$dir/index.json
for f in "$index" "$index.minisig" "$index.slhdsa" "$minisign_pub"; do [ -s "$f" ] || die "missing $f"; done
[ -s "$registry_pub" ] || die "no $registry_pub: the registry has no post-quantum public key yet"

minisign -V -q -p "$minisign_pub" -m "$index" || die "minisign signature doesn't verify"

work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
# SubjectPublicKeyInfo header of an SLH-DSA-SHA2-256s public key.
header='\x30\x50\x30\x0b\x06\x09\x60\x86\x48\x01\x65\x03\x04\x03\x18\x03\x41\x00'
verified=0
for key in $(grep -o 'slh-dsa-sha2-256s:[A-Za-z0-9+/=]*' "$registry_pub"); do
  { printf "$header"; printf '%s' "${key#*:}" | base64 -d; } > "$work/key.der"
  if openssl pkeyutl -verify -rawin -pubin -keyform DER -inkey "$work/key.der" \
    -pkeyopt context-string:oxitune-registry-v1 -in "$index" -sigfile "$index.slhdsa" >/dev/null 2>&1; then
    verified=1
  fi
done
[ "$verified" = 1 ] || die "SLH-DSA signature doesn't verify with $registry_pub"

jq -e '.format == 1 and (.sequence | type == "number") and (.expires | type == "number")' "$index" >/dev/null \
  || die "index.json needs format 1, sequence and expires"
sequence=$(jq -r .sequence "$index")
[ "$sequence" -gt "$published" ] || die "sequence $sequence is not above the published $published (rollback)"
seconds=$(($(jq -r .expires "$index") - $(date +%s)))
left=$((seconds / 86400))
[ "$seconds" -gt $((min_days * 86400)) ] || die "index.json is expired or valid for only $left more days"

# Every listed archive is present and unchanged.
count=0
while IFS=$'\t' read -r url sha; do
  file=$dir/${url##*/}
  [ -f "$file" ] || die "missing archive ${url##*/}"
  [ "$(sha256sum "$file" | cut -d' ' -f1)" = "$sha" ] || die "${url##*/} differs from the signed index"
  count=$((count + 1))
done < <(jq -r '.plugins[] | [.url, .sha256] | @tsv' "$index")
printf 'verified: sequence %s, %s archives, %s days left\n' "$sequence" "$count" "$left"
