# apple-root-ca-linux

**Install Apple's public root certificates into the Linux system CA trust store.**

## The problem

Apple signs the TLS certificates of its developer/backend endpoints
(`gs.apple.com`, Grandslam/GSA authentication, TSS, provisioning services)
with chains rooted at its **own CAs** (`Apple Root CA`, and friends).

Those roots are:

- ✅ trusted on every Mac/iPhone/iPad (shipped with the OS)
- ❌ **not in Mozilla's CA Certificate Program — and therefore not in any
  standard Linux trust store** (p11-kit / NSS / ca-certificates on Fedora,
  Debian, Ubuntu, Arch, …)

Apple never submitted these roots to Mozilla because web browsers never
need to visit those endpoints. But **Linux sideloading tools do**:

| Tool | Fails with |
|---|---|
| [Impactor](https://github.com/claration/impactor) | `RequestError: error sending request for url (https://gs.apple.com/…)` |
| [Sideloader](https://github.com/Dadoum/Sideloader) | segfault / `X-Apple-I-MD-RINFO` provisioning errors |
| [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) (tunneld) | TSS request failures |
| anisette / omnisette clients | Grandslam auth errors |

Typical symptom:

```
curl https://gs.apple.com/
curl: (60) SSL certificate problem: self-signed certificate in certificate chain
```

This affects **every** Linux distribution identically (Fedora, Debian, Arch,
…) — it is not a distro bug.

## The fix

```sh
sudo ./install.sh
```

That's it. `install.sh`:

1. Detects your trust-store mechanism (`update-ca-trust` on Fedora/RHEL/Arch,
   `update-ca-certificates` on Debian/Ubuntu)
2. Verifies every certificate is a self-signed **Apple** CA before installing
   (it refuses anything else)
3. Installs the anchors and refreshes the system trust store
4. Smoke-tests TLS against `gs.apple.com`

Verify afterwards:

```sh
curl -sI https://gs.apple.com/   # TLS now accepted (HTTP 403/200 is fine — the handshake is what matters)
```

## What gets installed

| Cert | Purpose |
|---|---|
| `AppleRootCA` (G1) | root of `gs.apple.com` TLS chains (Grandslam/GSA) |
| `AppleRootCA-G2` / `-G3` | Apple's current root generations |
| `AppleWWDRCAG2`–`G6` | Worldwide Developer Relations CAs (provisioning / signing) |

All certificates are Apple's **publicly published CAs**
(<https://www.apple.com/certificateauthority/>). Nothing private, nothing
generated. The `AppleRootCA` (G1) PEM included here is byte-identical to the
root served by `gs.apple.com` and published by Apple (SHA-256 fingerprint
`B0:B1:73:0E:CB:C7:FF:45:05:14:2C:49:F1:29:5E:6E:DA:6B:CA:ED:7E:2C:68:C5:BE:91:B5:A1:10:01:F0:24`).

## Removal

```sh
sudo ./uninstall.sh
```

## Security notes

- Only public Apple CA certs are installed — no intermediates, no leaf certs,
  no private keys.
- `install.sh` refuses any cert whose subject isn't Apple or that isn't a CA
  certificate.
- Trusting Apple's roots means Apple could theoretically issue TLS certs for
  *any* domain that your machine would then trust. This is the same trust
  decision every Mac makes by default. If that bothers you, uninstall after
  you're done sideloading.

## Why not ship a distro package?

PRs welcome — the install script is deliberately trivial so it can be
distro-packaged. Certs don't change often; roots are valid for decades.

## License

MIT — see [LICENSE](LICENSE). Certificates are Apple's, distributed as
published at <https://www.apple.com/certificateauthority/>.
