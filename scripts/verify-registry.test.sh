#!/usr/bin/env bash
# Throwaway keys only. Needs OpenSSL 3.5+, jq, minisign (CI: Alpine).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
cd "$work"

expect() { # ok|fail <what> <command...>
  local want=$1 what=$2 got=ok
  shift 2
  "$@" >/dev/null 2>&1 || got=fail
  [ "$got" = "$want" ] || { echo "FAILED: $what (expected $want)"; exit 1; }
}
check() { bash "$here/verify-registry.sh" d minisign.pub registry.pub "$@"; }

printf '\n\n' | minisign -G -W -f -p minisign.pub -s minisign.key >/dev/null
for name in pq other; do openssl genpkey -algorithm SLH-DSA-SHA2-256s -out $name.pem 2>/dev/null; done
line() { printf 'slh-dsa-sha2-256s:%s\n' "$(openssl pkey -in "$1" -pubout -outform DER | tail -c 64 | base64 -w0)"; }
line pq.pem > registry.pub

mkdir d
printf 'archive\n' > d/a-1.0.0.tar.gz
sha=$(sha256sum d/a-1.0.0.tar.gz | cut -d' ' -f1)
make() { # sequence expires [key]
  printf '{"format":1,"sequence":%s,"expires":%s,"plugins":[{"url":"https://example.invalid/a-1.0.0.tar.gz","sha256":"%s"}]}\n' \
    "$1" "$2" "$sha" > d/index.json
  minisign -S -s minisign.key -m d/index.json >/dev/null
  openssl pkeyutl -sign -rawin -inkey "${3:-pq.pem}" -pkeyopt context-string:oxitune-registry-v1 \
    -in d/index.json -out d/index.json.slhdsa
}
later=$(($(date +%s) + 180 * 86400))

make 100 "$later"
expect ok "a complete registry" check 99
expect fail "the same sequence again" check 100
expect fail "a rollback" check 101
expect fail "too close to expiry" check 99 181
mv d/index.json.slhdsa keep; expect fail "no post-quantum signature" check 99; mv keep d/index.json.slhdsa
printf ' ' >> d/index.json; expect fail "a changed index" check 99
make 100 "$later" other.pem; expect fail "another SLH-DSA key" check 99
make 100 "$later"; : > registry.pub; expect fail "no public key" check 99; line pq.pem > registry.pub
printf 'changed\n' > d/a-1.0.0.tar.gz; expect fail "a changed archive" check 99
rm d/a-1.0.0.tar.gz; expect fail "a missing archive" check 99
printf 'archive\n' > d/a-1.0.0.tar.gz
make 100 "$(($(date +%s) - 1))"; expect fail "an expired index" check 99 0
echo "verify-registry tests passed"
