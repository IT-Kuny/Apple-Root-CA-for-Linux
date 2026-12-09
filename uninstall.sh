#!/usr/bin/env bash
# apple-root-ca-linux — remove previously installed Apple CA anchors.
set -euo pipefail

RED='' ; GRN=''; NC=''
if [ -t 1 ]; then RED=$'\e[31m'; GRN=$'\e[32m'; NC=$'\e[0m'; fi
die() { printf '%s[FAIL]%s %s\n' "${RED}" "${NC}" "$*" >&2; exit 1; }
info() { printf '%s[+]%s %s\n' "${GRN}" "${NC}" "$*"; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo $0)"

removed=0
for d in /etc/pki/ca-trust/source/anchors /usr/local/share/ca-certificates; do
    [ -d "$d" ] || continue
    for f in "$d"/apple-Apple*.crt; do
        [ -f "$f" ] || continue
        rm -f "$f"
        info "removed: $f"
        removed=$((removed + 1))
    done
done

if command -v update-ca-trust >/dev/null 2>&1; then
    update-ca-trust extract && info "update-ca-trust: OK"
elif [ -x /usr/sbin/update-ca-certificates ]; then
    /usr/sbin/update-ca-certificates && info "update-ca-certificates: OK"
fi

if [ "${removed}" -gt 0 ]; then
    info "done — ${removed} anchor(s) removed"
else
    info "nothing to remove"
fi
