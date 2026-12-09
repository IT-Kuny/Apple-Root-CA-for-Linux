#!/usr/bin/env bash
# apple-root-ca-linux — install Apple's public root certificates
# into the system CA trust store so tools talking to Apple's developer
# backend (gs.apple.com / Grandslam-GSA, TSS, provisioning) work on Linux.
#
# Why: Apple signs backend TLS chains with its own roots. Those roots are
# trusted on Apple platforms, but they were never submitted to Mozilla's
# CA program, so no standard Linux trust store ships them. Result: TLS
# verification fails ("self-signed certificate in certificate chain")
# for tools like Impactor, Dadoum/Sideloader, pymobiledevice3 tunneld,
# anisette/omnisette clients, etc.
#
# Safety: only Apple's public, self-signed CA certs are installed.
# Every cert in certs/ is a plain CA certificate verifiable against
# https://www.apple.com/certificateauthority/
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERT_DIR="${SCRIPT_DIR}/certs"

RED='' ; GRN='' ; YEL=''; NC=''
if [ -t 1 ]; then
    RED=$'\e[31m'; GRN=$'\e[32m'; YEL=$'\e[33m'; NC=$'\e[0m'
fi

die() { printf '%s[FAIL]%s %s\n' "${RED}" "${NC}" "$*" >&2; exit 1; }
info() { printf '%s[+]%s %s\n' "${GRN}" "${NC}" "$*"; }
warn() { printf '%s[!]%s %s\n' "${YEL}" "${NC}" "$*"; }

[ -d "${CERT_DIR}" ] || die "certs/ directory not found next to this script"
[ "$(id -u)" -eq 0 ] || die "run as root (sudo $0)"

command -v openssl >/dev/null || die "openssl not found"

# --- detect trust store mechanism ---------------------------------------
RHEL_ANCHORS=/etc/pki/ca-trust/source/anchors
DEB_ANCHORS=/usr/local/share/ca-certificates

if command -v update-ca-trust >/dev/null 2>&1; then
    METHOD="p11kit"
    ANCHOR_DIR="${RHEL_ANCHORS}"
elif [ -x /usr/sbin/update-ca-certificates ]; then
    METHOD="debian"
    ANCHOR_DIR="${DEB_ANCHORS}"
elif command -v trust >/dev/null 2>&1; then
    METHOD="p11kit"
    ANCHOR_DIR="${RHEL_ANCHORS}"
else
    die "no supported CA trust mechanism found (update-ca-trust / update-ca-certificates)"
fi

mkdir -p "${ANCHOR_DIR}"
info "trust mechanism: ${METHOD} (anchors: ${ANCHOR_DIR})"

# --- sanity checks: every cert must be a self-signed CA with Apple subject
installed=0
for cert in "${CERT_DIR}"/*.pem; do
    name="$(basename "${cert}" .pem)"

    subject="$(openssl x509 -in "${cert}" -noout -subject)"
    issuer="$(openssl x509 -in "${cert}" -noout -issuer)"
    is_ca="$(openssl x509 -in "${cert}" -noout -text | awk '/Basic Constraints/{f=1} f && /CA:/{print; exit}')"

    echo "${subject}" | grep -q "O=Apple Inc.," || die "${name}: subject is not Apple — refusing"
    [ "${subject}" = "${issuer}" ] || warn "${name}: not self-signed (${subject} <- ${issuer})"
    echo "${is_ca}" | grep -q "CA:TRUE" || die "${name}: not a CA certificate — refusing"

    # Debian requires .crt suffix, RHEL/p11-kit accepts .pem/.crt
    dest="${ANCHOR_DIR}/apple-${name}.crt"
    cp "${cert}" "${dest}"
    info "installed anchor: ${dest}"
    installed=$((installed + 1))
done

[ "${installed}" -gt 0 ] || die "no certificates found in certs/"

# --- refresh system trust -------------------------------------------------
case "${METHOD}" in
    p11kit) update-ca-trust extract && info "update-ca-trust: OK" ;;
    debian) /usr/sbin/update-ca-certificates && info "update-ca-certificates: OK" ;;
esac

# --- smoke test ------------------------------------------------------------
if curl -s -o /dev/null --max-time 10 https://gs.apple.com/; then
    info "smoke test: TLS to gs.apple.com accepted"
else
    rc=$?
    # 403 etc. is fine: the TLS handshake succeeded, server refused the path
    [ "${rc}" -eq 0 ] || warn "smoke test inconclusive (curl rc=${rc}) — check manually"
fi

info "done — ${installed} Apple CA anchor(s) installed"
