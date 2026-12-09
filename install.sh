#!/usr/bin/env bash
# apple-root-ca-linux — fetch Apple's public root certificates directly from
# Apple, verify them against pinned SHA-256 fingerprints, and install them
# into the system CA trust store.
#
# Why: Apple signs backend TLS chains (gs.apple.com / Grandslam-GSA, TSS,
# provisioning) with its own CAs. Those roots are trusted on Apple platforms
# but were never submitted to Mozilla's CA program, so no standard Linux
# trust store ships them. Tools like Impactor, Dadoum/Sideloader or
# pymobiledevice3's tunneld then fail with
#   "SSL certificate problem: self-signed certificate in certificate chain".
#
# Supply-chain rule: this repo ships NO certificates. Everything is fetched
# live from www.apple.com and must match a pinned fingerprint, or the script
# aborts without installing anything.
set -euo pipefail

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

RED='' ; GRN='' ; YEL='' ; NC=''
if [ -t 1 ]; then
    RED=$'\e[31m'; GRN=$'\e[32m'; YEL=$'\e[33m'; NC=$'\e[0m'
fi

die() { printf '%s[FAIL]%s %s\n' "${RED}" "${NC}" "$*" >&2; exit 1; }
info() { printf '%s[+]%s %s\n' "${GRN}" "${NC}" "$*"; }
warn() { printf '%s[!]%s %s\n' "${YEL}" "${NC}" "$*"; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo $0)"
command -v openssl >/dev/null || die "openssl not found"
command -v curl >/dev/null || die "curl not found"

# --- pinned SHA-256 fingerprints (no colons) ---------------------------------
# Each entry: "<name>|<sha256>|<source>"
#   source = https URL on www.apple.com (DER file), or
#            "chain:gs.apple.com" = extract root from the live TLS chain
#            (AppleRootCA G1 is no longer linked on the CA index page).
PINNED=(
"AppleRootCA|B0B1730ECBC7FF4505142C49F1295E6EDA6BCAED7E2C68C5BE91B5A11001F024|chain:gs.apple.com"
"AppleRootCA-G2|C2B9B042DD57830E7D117DAC55AC8AE19407D38E41D88F3215BC3A890444A050|https://www.apple.com/certificateauthority/AppleRootCA-G2.cer"
"AppleRootCA-G3|63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179|https://www.apple.com/certificateauthority/AppleRootCA-G3.cer"
"AppleWWDRCAG2|9ED4B3B88C6A339CF1387895BDA9CA6EA31A6B5CE9EDF7511845923B0C8AC94C|https://www.apple.com/certificateauthority/AppleWWDRCAG2.cer"
"AppleWWDRCAG3|DCF21878C77F4198E4B4614F03D696D89C66C66008D4244E1B99161AAC91601F|https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer"
"AppleWWDRCAG4|EA4757885538DD8CB59FF4556F676087D83C85E70902C122E42C0808B5BCE14C|https://www.apple.com/certificateauthority/AppleWWDRCAG4.cer"
"AppleWWDRCAG5|53FD008278E5A595FE1E908AE9C5E5675F26243264A5A6438C023E3CE2870760|https://www.apple.com/certificateauthority/AppleWWDRCAG5.cer"
"AppleWWDRCAG6|BDD4ED6E74691F0C2BFD01BE0296197AF1379E0418E2D300EFA9C3BEF642CA30|https://www.apple.com/certificateauthority/AppleWWDRCAG6.cer"
)

# --- helpers -------------------------------------------------------------------
check_is_apple_ca() {
    # $1 = PEM path, $2 = name
    local subject issuer is_ca
    subject="$(openssl x509 -in "$1" -noout -subject)"
    issuer="$(openssl x509 -in "$1" -noout -issuer)"
    is_ca="$(openssl x509 -in "$1" -noout -text | awk '/Basic Constraints/{f=1} f && /CA:/{print; exit}')"

    echo "${subject}" | grep -q "O=Apple Inc.," || die "$2: subject is not Apple — refusing"
    echo "${is_ca}" | grep -q "CA:TRUE" || die "$2: not a CA certificate — refusing"
    [ "${subject}" = "${issuer}" ] || warn "$2: not self-signed (${subject} <- ${issuer})"
}

fp_pem() { openssl x509 -in "$1" -noout -fingerprint -sha256 | sed 's/.*=//;s/://g'; }

# --- fetch + verify every cert --------------------------------------------------
info "fetching certificates directly from Apple (nothing is shipped in this repo)"

verified_pems=()
for entry in "${PINNED[@]}"; do
    name="${entry%%|*}"; rest="${entry#*|}"
    pin="${rest%%|*}"; source="${rest#*|}"
    pem="${WORK_DIR}/${name}.pem"

    if [[ "${source}" == chain:* ]]; then
        host="${source#chain:}"
        info "${name}: extracting root from live TLS chain of ${host}"
        chain_pem="${WORK_DIR}/${name}.chain"
        if ! openssl s_client -connect "${host}:443" -servername "${host}" -showcerts </dev/null 2>/dev/null \
                | awk '/BEGIN CERT/{n++} n' > "${chain_pem}"; then
            die "${name}: could not fetch TLS chain from ${host}"
        fi
        # last cert in the chain = root
        awk 'BEGIN{RS="-----END CERTIFICATE-----\n"} /BEGIN CERTIFICATE/ {last=$0} \
            END{if (last != "") printf "%s-----END CERTIFICATE-----\n", last}' \
            "${chain_pem}" > "${pem}"
        grep -q "BEGIN CERTIFICATE" "${pem}" || die "${name}: no certificate found in TLS chain"
    else
        info "${name}: downloading ${source}"
        der="${WORK_DIR}/${name}.der"
        curl -fsSL --max-time 30 -A "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36" \
            "${source}" -o "${der}" || die "${name}: download failed"
        openssl x509 -inform der -in "${der}" -out "${pem}" 2>/dev/null \
            || die "${name}: downloaded file is not a certificate"
    fi

    fp="$(fp_pem "${pem}")"
    [ "${fp}" = "${pin}" ] || die "${name}: fingerprint mismatch! got ${fp}, pinned ${pin} — aborting, nothing installed"

    check_is_apple_ca "${pem}" "${name}"
    verified_pems+=("${pem}")
    info "${name}: fingerprint OK (${pin:0:16}…)"
done

# --- detect trust store mechanism ---------------------------------------------
RHEL_ANCHORS=/etc/pki/ca-trust/source/anchors
DEB_ANCHORS=/usr/local/share/ca-certificates

if command -v update-ca-trust >/dev/null 2>&1; then
    METHOD="p11kit"; ANCHOR_DIR="${RHEL_ANCHORS}"
elif [ -x /usr/sbin/update-ca-certificates ]; then
    METHOD="debian"; ANCHOR_DIR="${DEB_ANCHORS}"
elif command -v trust >/dev/null 2>&1; then
    METHOD="p11kit"; ANCHOR_DIR="${RHEL_ANCHORS}"
else
    die "no supported CA trust mechanism found (update-ca-trust / update-ca-certificates)"
fi

mkdir -p "${ANCHOR_DIR}"
info "trust mechanism: ${METHOD} (anchors: ${ANCHOR_DIR})"

installed=0
for pem in "${verified_pems[@]}"; do
    name="$(basename "${pem}" .pem)"
    # Debian requires .crt suffix; RHEL/p11-kit accepts both
    dest="${ANCHOR_DIR}/apple-${name}.crt"
    cp "${pem}" "${dest}"
    info "installed anchor: ${dest}"
    installed=$((installed + 1))
done

case "${METHOD}" in
    p11kit) update-ca-trust extract && info "update-ca-trust: OK" ;;
    debian) /usr/sbin/update-ca-certificates && info "update-ca-certificates: OK" ;;
esac

# --- smoke test ---------------------------------------------------------------
if curl -s -o /dev/null --max-time 10 https://gs.apple.com/; then
    info "smoke test: TLS to gs.apple.com accepted"
else
    rc=$?
    # non-zero curl rc other than 60 (cert) means the handshake layer changed;
    # 403 responses are fine because curl returns 0 on HTTP error codes
    if [ "${rc}" -eq 60 ]; then
        die "smoke test: gs.apple.com STILL fails certificate verification"
    fi
    warn "smoke test inconclusive (curl rc=${rc}) — check manually"
fi

info "done — ${installed} verified Apple CA anchor(s) installed"
