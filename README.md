# Apple Root CA for linux

> **Why does every Linux sideloading tool break against `gs.apple.com`?
> Because Apple's backend TLS chains root at CAs your distro has never
> heard of — on any distro, forever, by design.**

## The 10-second demo

Run this on **any** Linux box — Fedora, Debian, Ubuntu, Arch, whatever:

```sh
curl -sI https://gs.apple.com/
```

```
curl: (60) SSL certificate problem: self-signed certificate in certificate chain
```

Your browser can't hit that URL, so nobody ever shipped the trust for it.
But sideloading tools hit it constantly — it's Apple's **Grandslam/GSA
authentication endpoint**, the thing that decides whether you may talk to
Apple's developer backend at all.

## Where this bites you

Real error messages from real tools, all caused by the same missing root:

| Tool | What you see |
|---|---|
| **[Impactor](https://github.com/claration/impactor)** | `RequestError: error sending request for url (https://gs.apple.com/…Grandslam2…)` |
| **[Sideloader](https://github.com/Dadoum/Sideloader)** | segfault during login, or `No entry with index 'X-Apple-I-MD-RINFO' has been found` |
| **[pymobiledevice3](https://github.com/doronz88/pymobiledevice3)** tunneld | TSS/`gs.apple.com` request failures during DDI mount |
| anisette / omnisette clients | Grandslam auth errors |

We hit three of those in one night while setting up a JIT server and
SideStore install on Linux. Every "fix" guide out there says "install Apple
certs" and then stops. So: here's the repo.

## The actual cause (This is not a distro bug!)

- Linux trust stores ship **Mozilla's CA program** — the roots Firefox trusts.
- `gs.apple.com` serves a chain rooted at **`Apple Root CA`** (then
  `Apple Server Authentication CA`, then the leaf).
- Apple never submitted that root to Mozilla — no browser ever visits
  Grandslam, so why would they. It's only trusted on Apple platforms.
- Result: **every** Linux TLS client that isn't Apple rejects the chain.

Not your distro's fault, not a version regression, and updating won't fix it.

## Fix it

```sh
git clone https://github.com/IT-Kuny/apple-root-ca-linux.git
cd apple-root-ca-linux
sudo ./install.sh
```

`install.sh` **ships no certificates** — everything is fetched live and
verified before anything touches your trust store:

1. Downloads the certs **directly from www.apple.com**
   (one exception: `AppleRootCA` G1 is no longer listed on Apple's CA index
   page, so the script extracts it from the live `gs.apple.com` TLS chain)
2. Verifies every cert against a **pinned SHA-256 fingerprint** — any
   mismatch aborts the run before installing *anything*
3. Re-checks each cert is a self-signed Apple CA (subject + Basic
   Constraints)
4. Detects your trust mechanism (`update-ca-trust` on Fedora/RHEL/Arch,
   `update-ca-certificates` on Debian/Ubuntu) and installs the anchors
5. Smoke-tests the TLS handshake against `gs.apple.com`

If Apple rotates a root someday, the pin fails loudly and you get to
decide whether to trust the new one — instead of silently trusting
whatever the network serves.

Then this is what you want to see:

```sh
$ curl -sI https://gs.apple.com/
HTTP/1.1 403 Forbidden      # 403/200 = handshake OK; the path is just not meant for you
```

Undo any time:

```sh
sudo ./uninstall.sh
```

## What gets installed

8 public Apple CAs, all published at
[apple.com/certificateauthority](https://www.apple.com/certificateauthority/):

| Cert | What it's the root of |
|---|---|
| `AppleRootCA` (G1) | `gs.apple.com` TLS chains (Grandslam/GSA) — SHA-256 `B0:B1:73:0E:…:F0:24` |
| `AppleRootCA-G2`, `-G3` | Apple's current root generations |
| `AppleWWDRCAG2`–`G6` | Worldwide Developer Relations (provisioning / signing) |

Nothing private, nothing generated, **nothing vendored** — the repo is
four files, and every certificate arrives at runtime from Apple, pinned
by fingerprint:

```
AppleRootCA      B0:B1:73:0E:CB:C7:FF:45:…:F0:24   (from live gs.apple.com chain)
AppleRootCA-G2   C2:B9:B0:42:DD:57:83:0E:…:44:A0:50
AppleRootCA-G3   63:34:3A:BF:B8:9A:6A:03:…:53:E9:17:9
AppleWWDRCAG2    9E:D4:B3:B8:8C:6A:33:9C:…:8AC9:4C
AppleWWDRCAG3–G6 (fingerprint-pinned, from apple.com/certificateauthority)
```

## Tested

Developed and function-tested on Fedora 43 and Debian 13 (live fetch,
pin check, install, smoke test, and clean removal via `uninstall.sh`).

## Honest security disclosure

Trust has consequences: after installing, Apple could issue TLS certs for
*any* domain that your machine would accept. That is exactly the same trust
a Mac exercises by default — but you should decide consciously, not
accidentally. If you only need this for a one-off sideload, run
`uninstall.sh` afterwards. Your call.

## Why not a distro package?

Roots live for decades and change rarely; the fix is 100 lines of shell.
Patches for an RPM/DEB/AUR split are welcome — the script is deliberately
trivial so packaging stays boring.

## License

MIT — see [LICENSE](LICENSE). Certificates © Apple, distributed as
published by Apple.
