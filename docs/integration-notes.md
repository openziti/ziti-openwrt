# Integration notes

Working ZET `.ipk` produced for `aarch64_cortex-a53` on OpenWRT 23.05.5 musl.
See `docs/lessons-learned.md` for the full narrative; this file is the
checklist + the resolved/open TODOs.

## Pinned versions

| Component             | Version  | Source                                               |
|-----------------------|----------|------------------------------------------------------|
| OpenWRT release line  | 23.05.5  | stable, except where target requires SNAPSHOT (below)|
| ziti-edge-tunnel      | v1.18.1  | github.com/openziti/ziti-tunnel-sdk-c (PKG_RELEASE 9) |
| ziti (router)         | v1.6.15  | github.com/openziti/ziti, prebuilt linux-{arm64,amd64}|

## Reconciled cross-package conventions

After Stream A-E ran in parallel, two conflicts surfaced and were resolved
during the integration pass:

1. **Init script names.** ZET ships `/etc/init.d/ziti-edge-tunnel`; router ships
   `/etc/init.d/ziti-router`. The LuCI rpcd backend and ACL were originally
   speced against `/etc/init.d/ziti` -- now updated to call
   `/etc/init.d/ziti-edge-tunnel`. There is no unified wrapper init script.
2. **UCI files split.** ZET owns `/etc/config/ziti`; router owns
   `/etc/config/ziti-router`. The earlier draft `option mode 'tunnel|router|both'`
   in `architecture.md` is removed -- enable each daemon independently via its
   own UCI file. LuCI today only manages `ziti.main`; a router tab is a future
   addition.

## Open TODOs (must resolve before shipping)

1. **PKG_HASH placeholders.** *(Resolved.)* Hashes resolved from upstream and
   pinned:
   - `ziti-edge-tunnel`: see `PKG_HASH` in `package/ziti-edge-tunnel/Makefile`
     (codeload source tarball at `refs/tags/v1.18.1` as of this writing; recompute
     on every version bump).
   - `ziti-router-bin` (per-arch via `ifeq ($(ARCH),...)`):
     - aarch64 / `ziti-linux-arm64-1.6.15.tar.gz`:
       `f004816086d98260b66f3d4b8f9a2e86af3b38eb49b4a59292adbe1582433996`
     - x86_64 / `ziti-linux-amd64-1.6.15.tar.gz`:
       `5c52d73d42ac7051686077ec73a150b2c7e9cce78aebeb41b39ee14ee94f1d1e`
   - Bump per-arch values whenever `PKG_VERSION` changes; values come from
     `https://github.com/openziti/ziti/releases/download/v<ver>/checksums.sha256.txt`.
2. **GL-BE3600 SDK targeting.** *(Resolved by Stream G -- URL needs periodic
   refresh.)* `tools/build-sdk.ps1` now has a dedicated
   `aarch64_cortex-a53_ipq53xx` target key mapped to `qualcommax/ipq53xx` and
   listed in `$SnapshotOnlyTargets`, so it auto-derives a snapshots SDK URL.
   Build with
   `./tools/build-sdk.ps1 -Target aarch64_cortex-a53_ipq53xx -Package ziti-edge-tunnel`.
   Caveat: the SNAPSHOT tarball filename embeds the current upstream gcc
   version and rolls forward whenever OpenWRT bumps the toolchain; if the
   default 404s, pass `-SdkUrl` with the live filename from
   <https://downloads.openwrt.org/snapshots/targets/qualcommax/ipq53xx/> or
   bump `$snapGcc` in `Get-SdkUrl`. The default `aarch64_cortex-a53` (mvebu)
   key is unchanged. Note: Stream G's sandbox also blocked outbound network
   access, so the exact current `gcc-<ver>` was not empirically verified --
   the seeded default (`gcc-13.3.0_musl`) reflects recent OpenWRT main and
   may already be stale.
3. **mbedtls vs openssl for ZET.** *(Resolved -- using openssl.)* OpenWRT's
   mbedtls is built without the debug API (`mbedtls_debug_set_threshold`)
   which tlsuv's mbedtls engine references unconditionally, causing link
   errors. Switched to `TLSUV_TLSLIB=openssl` + `+libopenssl` in DEPENDS.
   Matches NetFoundry's choice for the same reason.
4. **PowerShell parse check.** *(Resolved.)* All `.ps1` files under `tools/`
   (build-sdk, build-matrix, test-qemu, qemu-helpers, publish-feed,
   feed-server) AST-parse cleanly under `pwsh`. Re-run
   `pwsh -NoProfile -File tools/.cache/parse-all.ps1` after edits.
5. **arm_cortex-a7 SDK mapping.** Best-effort in the matrix script; may need
   per-device override. Document any device that requires a different SDK.
6. **Feed signing key custody.** *(Resolved -- see
   `docs/feed-publishing-setup.md`.)* The production usign secret key lives
   as a GitHub Actions repository secret named `USIGN_SECRET_KEY`. Only the
   `publish` job in `.github/workflows/publish-feed.yml` consumes it; the
   build jobs never see it. The matching `pub.key` is committed at
   `docs/pub.key` and republished to the feed root at deploy time.
7. **Feed hosting target.** *(Resolved -- see
   `docs/feed-publishing-setup.md`.)* `.github/workflows/publish-feed.yml`
   builds the matrix, runs `tools/publish-feed-ci.sh`, and pushes
   `build/feed/` to a `gh-pages` branch via
   `peaceiris/actions-gh-pages@v3`. The maintainer enables Pages once on
   that branch and the canonical feed lives at
   `https://openziti.io/ziti-openwrt/`.
8. **GL-BE3600 ABI mismatch:** see `docs/gl-inet-sdk-research.md` for option matrix.
9. **GL.iNet QSDK install path:** see `docs/install-gl-inet.md` for the
   end-to-end recipe (arch-label repack, dropbear `scp -O`, ziti0 verify) --
   verified working on a live GL-BE3600.

## Resolved by Stream J (public-feed publishing pipeline)

- `.github/workflows/publish-feed.yml` -- glue-only workflow (matrix build,
  router build, signed publish + gh-pages deploy). All real logic lives in
  `tools/*.sh` so a maintainer can reproduce the run locally.
- `tools/publish-feed-ci.sh` -- stages downloaded artifacts into
  `build/feed-input/`, materializes `USIGN_SECRET_KEY` to a 0600 file in the
  publish job's workspace, runs the existing `publish-feed` container, and
  shreds the secret immediately after.
- `tools/publish-feed.sh` -- extended with a `REPACK_TO_ARCH` env var
  ("src:dst[,src:dst]"). For each pair, the script materializes a sibling
  per-arch dir whose ipks have the inner control `Architecture:` line
  rewritten (binaries unchanged). Default in CI: rewrite
  `aarch64_cortex-a53` -> `aarch64_cortex-a53_neon-vfpv4` so GL.iNet QSDK
  users install with no local repack.
- `tools/collect-ipks.sh`, `tools/merge-artifacts.sh` -- small helpers the
  workflow uses to keep the SDK output trim and to flatten downloaded
  artifact dirs back into the per-target layout `publish-feed-ci.sh`
  expects.
- `docs/feed-publishing-setup.md` -- one-time maintainer checklist (push
  repo, generate keypair, push secret, commit pub.key, enable Pages,
  trigger first run, verify, document URLs).

## Resolved by Stream I (feed publishing)

- `tools/publish-feed.ps1` -- mirrors `build/<target>/*.ipk` into a feed dir,
  generates `Packages` + `Packages.gz` per target, optionally usign-signs
  `Packages.sig`, and writes a top-level `feed-info.json`.
- `tools/publish-feed.sh` + `tools/Dockerfile.feed` -- the actual `.ipk`
  parsing (ar -> control.tar.gz -> control) and `usign` invocation runs in a
  small alpine container, so the host needs only Docker + PowerShell.
- `tools/feed-server.ps1` -- dev-only `python -m http.server` over the feed
  directory for local sanity checks. Not for production.
- `docs/feed-hosting.md` -- usign keypair generation, publish workflow,
  GitHub Pages walkthrough (primary), S3 alternative, GL.iNet "Manage
  Sources" UI steps, `customfeeds.conf` CLI form, and how to install the
  public key under `/etc/opkg/keys/<key-id>` on the device.

## Resolved: on-device safeguards + DNS integration (live on a GL-BE3600)

These were built and live-verified on a GL-BE3600 running full-tunnel from a foreign (cowork) uplink. The
overarching hard rule across all of them: the wifi/internet -- and especially DNS -- must NEVER stop. Every failure
path falls open to plain direct internet; fail-closed is only ever the result of a SUCCESSFUL verification.

### Continuous resilience watchdog (`ziti-guard` service) -- was "mid-session black-hole", now resolved

- `/etc/init.d/ziti-guard` is a SEPARATE procd service running `/usr/libexec/ziti-boot-guard watchdog`. It is
  deliberately not a child of the ziti-edge-tunnel service. The normal fall-open no longer stops ZET, but the
  fallback teardown still calls `/etc/init.d/ziti-edge-tunnel stop`, which would kill a child instance mid-teardown.
- ROUTE-BASED trigger: it guards whenever EITHER wildcard half (`0.0.0.0/1` or `128.0.0.0/1`) points at `ziti0`
  (`wildcard_any`), regardless of whether `tunnel_mode=full` is set in UCI. Calling the tunnel healthy still needs
  both halves (`wildcard_active`), so a half-withdrawn intercept fails the check inside the guarded branch instead of
  escaping it and taking a working bypass down with it. Route-based matters because this device's full tunnel has
  come from an enrolled wildcard identity, not the LuCI toggle.
- Every `watchdog_interval` (default 10s) it runs `egress_ok`: (1) both `/1` routes on `ziti0`; (2) any one of the
  configurable probe targets answering over HTTPS through the tunnel; (3) the optional egress-IP assertion; (4) a
  UDP/53 lookup through the tunnel, because a tcp-only intercept passes every HTTPS probe while every name lookup
  fails. The DNS probe runs while bypassed too, at most once a minute, through a temporary exemption rule on the
  `dst` candidate sequence, and the bypass is never lifted without it passing: the HTTPS probe alone cannot tell a
  tunnel that resolves names from one that does not. After `watchdog_fails` (default 3)
  consecutive failures it runs `fall_open`. `watchdog_grace` (default 20s) delays the first check after a (re)start.
- The watchdog owns the fail-closed step. On a tick where egress is proven and `tunnel_mode=full`, `close_lan_wan`
  removes `lan->wan` forwarding and enables the `block-dns-leak-wan` REJECT, and only if an enabled `lan->ziti`
  forwarding exists: the probes run from the router (OUTPUT) and say nothing about whether clients (FORWARD) can
  reach the ziti zone. The LuCI toggle no longer removes `lan->wan` when switching to full; it used to, before anything
  had proved the tunnel carried a packet. Every path that can leave clients on a dead tunnel puts the direct path
  back through `ensure_lan_wan`: every fall-open, the watchdog's nothing-to-guard branch, its exit trap, and
  `ziti-boot-guard open-direct`, which `ziti-guard stop` and the package prerm call. `open-direct` is
  `cmd_open_direct`: it runs `ensure_lan_wan` and then also lifts the bypass if no `/1` route points at `ziti0`
  any more, since with nothing left to guard nothing would keep that table current. `ziti-guard stop` calls it
  from `service_stopped`, after `procd_kill`, not from `stop_service`: run before the kill, the dying watchdog's
  own last tick could close `lan->wan` again right after it had been restored. The exit trap finishes inside
  procd's 5s term timeout because every wait in the watchdog loop is interruptible. The package prerm stops
  `ziti-guard` first, then `ziti-edge-tunnel`, then runs `open-direct`, so the watchdog cannot react to the
  tunnel going away and no `/1` route outlives it.
- `fall_open` is the single owner of failure transitions. It restores `lan->wan` first, then diverts around the
  tunnel WITHOUT stopping it: bypass table 9920 is filled with a copy of `main` minus every `ziti0` route and
  terminated by `unreachable default`, and one `ip rule ... priority 9920` activates it. A probe exemption rule
  sends traffic sourced from the `ziti0` address back to `main`, so the watchdog's own probe still tests the
  tunnel. ZET keeps running, so overlay SSH survives the failure. If the uplink moves while bypassed, the table is
  refilled. The bypass path is taken only while ZET is actually running: with no tunnel process there is nothing
  to divert around and the snapshot would be one nothing refreshes, so `fall_open` goes straight to teardown --
  stop ZET, flush both `/1` routes, restore `lan->wan`, re-check, log LOUD if routes persist. The same teardown is
  the fallback when the copied table has no real default.
- Lifting the bypass is deliberately slower than installing it. A passing health check lifts it at once. Otherwise
  it is lifted only after the reason to guard has been gone for 180s unbroken (`BYPASS_SETTLE`), or immediately
  when `boot_verify=0`. Qualifying reasons: procd holds no instance, a LuCI Stop, or split mode with ZET running
  and no intercept. ZET merely being absent is NOT one: across a restart, a reload or a crash respawn the bypass
  stays up and keeps following the uplink until the tunnel is proved healthy again. Proven on hardware
  2026-12-21: a bypass held for 90s across `/etc/init.d/ziti-edge-tunnel restart` with the new process frozen.
- The probe exemption rules do not sit at fixed priorities. Each kind walks a sequence of candidates below the
  bypass priority and takes the first that is free or already its own -- `src` the odd offsets (p-1, p-3, p-5...),
  `dst` the even ones (p-2, p-4, p-6...), so the two kinds can never collide. Rules the guard does not own are
  still never touched; it steps past them instead of giving up. Before this, one foreign rule at p-1 left the
  probe exemption uninstalled, which made recovery undetectable and parked the router on the direct path
  indefinitely. Found and then fixed on hardware 2026-12-21.
- After a fallback teardown the watchdog restarts the tunnel on a backoff (`watchdog_retry_delays`, default
  5/10/20/30 minutes, the last repeating, each clamped to at least 60s), and only once a controller answers over
  the current uplink. `watchdog_retry=0` stays fallen open until a reboot. No retry ever runs while boot-autostart
  is disabled or after a LuCI Stop, which writes `/var/run/ziti-edge-tunnel.user-stopped`: both are re-checked on
  every tick, immediately before each automatic restart, and either one clears the pending retry state. An
  operator who stops the tunnel does not get it started again by a fall-open that predates the stop.
- Driver: a real incident. The exit terminator died mid-session (ZDEW drops its terminator), ZET kept the `/1` routes
  installed with no working exit, and all client traffic black-holed until a manual stop. The boot-only guard did not
  catch it because it was mid-session -- hence this continuous watchdog.
- UI-configurable (LuCI Settings -> Resilience watchdog): `watchdog_probes` (DynamicList), `watchdog_interval`,
  `watchdog_fails`, `watchdog_timeout`, `watchdog_grace`, `verify_expect_ip`. Read live each tick (except grace).

### Boot guard: preflight + `/etc/hosts` pin refresh

- `preflight` runs in the ziti-edge-tunnel init BEFORE starting ZET, and only when UCI says `tunnel_mode=full`:
  refresh-hosts, then confirm a controller is reachable over the current uplink; if not, `fall_open` and do NOT
  start ZET -- so the `/1` routes never install when the tunnel cannot work (no black-hole over a dead controller /
  captive portal). In split mode it records `preflight: split mode, no gate` and lets ZET start. That string is about
  the boot gate only; the watchdog still guards any wildcard intercept that comes up afterwards (see the Deferred
  note below). The one-shot `verify` subcommand is gone: the watchdog's first check after `watchdog_grace` does
  that job, along with the boot accounting behind `max_boot_failures`.
- `refresh-hosts` re-resolves EVERY controller (`ztAPI` + `ztAPIs[]`) across all enabled identities via direct DNS
  (busybox `nslookup`, bypassing `/etc/hosts`) and maintains a marker-delimited managed block in `/etc/hosts`. It
  writes the file only when the block's content actually changes, and sends dnsmasq a HUP when it does, so an
  unchanged refresh every tick costs no write and no restart. A stray END marker with no BEGIN no longer swallows
  the lines after it. Cleans stale pins (a changed controller IP otherwise blocks ZET from ever connecting). Also
  runs on enroll (rpcd).
- Failure counter `/etc/ziti/autostart-failures`; after `max_boot_failures` (3) boot-autostart is disabled. State is
  surfaced in LuCI status (`guard_state`, `boot_failures`) as a "Last boot check" row.
- **Every boot starts open.** `close_lan_wan` edits `/etc/config/firewall`, which persists, so a clean shutdown
  puts the forwarding back through `ziti-guard stop` but a power cut -- the normal way a travel router goes off --
  does not, and the next boot would otherwise come up fail-closed before anything had proved the tunnel. Both
  preflight and the watchdog's own startup therefore call `ensure_lan_wan` unconditionally, before any check and
  regardless of mode. Only a healthy watchdog tick closes it again. Preflight alone is not enough, because it does
  not run when the tunnel is not set to start.

### OpenZiti DNS integration -- was "DNS coexistence / resolve-as-home" deferred, now resolved

- Bulletproof by design: dnsmasq ALWAYS keeps its own direct default resolver, untouched. We only ADD per-domain
  forwarding of chosen domains to ZET's resolver. If ZET/the tunnel is down, ONLY those domains fail; all other DNS
  resolves via dnsmasq's default. No single point of failure, no coupling to the watchdog/fall-open. NEVER point
  dnsmasq's only upstream at ZET.
- `ziti-boot-guard dns-sync` programs dnsmasq via UCI: adds `notinterface ziti0` (dnsmasq otherwise binds ziti0's IP
  and occupies the resolver address), rebuilds `server=/<domain>/<resolver-ip>` entries, commits, reloads dnsmasq.
  It records what it adds in `ziti.main.managed_dns_servers` and retires only those on the next run. It used to
  delete any server rule pointing into `100.64.0.0/10`, which would have removed Tailscale's MagicDNS
  (`100.100.100.100`) on a box that is also a tailnet node. Idempotent; runs on ZET start.
- GOTCHA discovered live: ZET's embedded resolver is at the **`.2`** of the DNS range -- `100.64.0.2` for the default
  `100.64.0.0/10` -- NOT `.1`. `.1` is the tun's own local IP (delivered locally to nothing). `100.64.0.2` routes
  into `ziti0` (there is a `100.64.0.0/10 dev ziti0` route). dnsmasq must forward to `.2`. Our build writes ZET's own
  `nameserver 100.64.0.2` line to `/var/run/ziti-edge-tunnel/resolv.conf`, never the shared `/etc/resolv.conf`, so a
  stopped tunnel cannot leave the router pointed at a dead resolver.
- ZET is started with `--dns-upstream <ip>` (e.g. a home pi-hole at a home LAN IP). Non-Ziti-service names hitting
  ZET's resolver are forwarded there; because the home resolver IP is itself inside the wildcard intercept, that query
  rides the tunnel and resolves at home. Ziti service names (e.g. `name.svc.0.ziti`) resolve to synthetic `100.64.x`.
- UCI: `ziti_dns_domains` (list of domains, e.g. an overlay suffix + a home DHCP domain), `dns_upstream` (home
  resolver), `dns_resolver_ip` (default `100.64.0.2`). LuCI: "OpenZiti DNS" settings section. Changes take effect on
  the next ziti-edge-tunnel restart (init runs `dns-sync` on start).
- Proven live from the cowork facility: a home name resolved via the home pi-hole over the tunnel to its home LAN IP;
  a Ziti service name resolved to a synthetic `100.64.x`; a public name resolved via dnsmasq's default (unaffected).

### Controller addresses are bypassed, so anything co-located on the controller host is NOT tunneled

Observed live on a GL-BE3600 with a full-tunnel `internet-exit-svc` (`0.0.0.0/1` + `128.0.0.0/1`, tcp+udp, ports
1-65535) whose exit is at home. SSH to the controller host timed out while all other egress worked and showed the
home exit IP. The cause is not a black-hole:

```
ip route get 3.18.113.172   ->  via 192.168.20.1 dev sta1     # explicit /32 bypass, direct out the uplink
ip route get 1.1.1.1        ->  dev ziti0 src 100.64.0.1      # everything else tunnels
```

ZET installs a `/32` bypass route for every controller address so its own control channel cannot be swallowed by
its own wildcard intercept. That is the anti-wedge behavior the buildlog asks for, and it is correct. The
consequence is easy to miss: **any other service reachable at a controller's IP inherits the bypass.** Traffic to
it leaves via the current uplink, with the current uplink's public source address, not through the overlay exit.

This bites hardest with source-IP allowlists. An AWS security group that permits SSH only from a home IP will drop
those connections while roaming, because the bypass means the packets never reach the home exit. Symptom is a
plain connect timeout.

- Do NOT "fix" this by forcing the controller `/32` into `ziti0`. SSH would work and the control channel would
  wedge, which is the failure the bypass exists to prevent.
- The fix is to dial by NAME instead of by IP. Name-based `intercept.v1` addresses are not subject to the `/32`
  bypass, so a service on a Ziti-only name (hosted `host.v1` at `127.0.0.1:22` on the target box, the same shape as
  the `glinet.ssh` service this repo already uses) rides the overlay and terminates on the box itself. No
  security-group change is needed at all, since the connection never arrives from an internet address.
- Diagnosing this is a routing question, not a log question. `ip route get <ip>` answers it in one line. Note that
  `on_tcp_client_err ... err=-14` lines (lwIP `ERR_RST`) are NOT evidence for it; on this device they appear
  continuously as background noise from the watchdog's own probe connections.

## Deferred (not blocking first build)

- Live per-identity controller / connection status in LuCI (needs ZET IPC
  socket integration). Today only service-level status is shown.
- `ziti-guard` reports `preflight: split mode, no gate` while a service intercepts `0.0.0.0/1` + `128.0.0.0/1`.
  The claim that this leaves a full tunnel un-gated is too broad. What the string means is narrower: the boot
  preflight reads `tunnel_mode` from UCI, so with `tunnel_mode=split` a wildcard intercept
  handed down from the controller starts without the controller-reachability check. Everything after start IS gated:
  the watchdog keys on the live `ziti0` routes, so it probes that intercept and falls open on failure exactly as in
  full mode. What split mode really skips is the fail-closed step, which the watchdog applies only when
  `tunnel_mode=full`, so in split mode `lan->wan` is never closed and any client traffic that escapes the intercept
  goes straight out the uplink. Seen on hardware 2026-12-21: adding the `travel-clients` attribute to `pptr1` on
  the controller authorized it for `internet-exit-svc`, and ZET installed `0.0.0.0/1 dev ziti0` as soon as it saw
  the service, while `uci get ziti.main.tunnel_mode` still read `split`. A controller-side policy change alone is
  therefore enough to put a router into a full tunnel with its boot gate stood down. It did no harm only because
  `lan -> ziti` forwarding was already staged and the exit was up. Still open: have preflight read the live routes
  too, warn when UCI and the live intercept disagree, and make the status string say which gate it means.
- L2 data path: evaluated, deferred, and off the travel router. **ICMP is not a goal.** Ping against Ziti services
  is not wanted (decided 2026-12-10, backlog D5), and both reasons the evaluation found for adopting L2 depended on
  wanting ICMP, so neither stands. ZET's `intercept.v1` path carries TCP and UDP, which covers every service the
  travel router dials, and the watchdog's health checks are HTTPS and UDP/53, not ping. Unverified: the evaluation's
  own write-up was not in the repo when this note was written, so its two reasons are not restated here. Revisit
  only if a service turns up that cannot run over TCP or UDP.
- rpcd does not pick up `/usr/libexec/rpcd/ziti` on install, because it only scans that directory at startup. The
  LuCI tabs then render but every call returns `-32000: Object not found`. `postinst` should
  `/etc/init.d/rpcd restart` (and drop `/tmp/luci-indexcache.*`) the way it already handles `ziti-guard`.
- `.pot` translation extraction for LuCI app.
- `logread` tab in LuCI.
- aarch64 on-device validation. Stream E's QEMU harness covers x86_64 only;
  GL-BE3600 needs separate target-board verification.
- Persistence test across reboots (overlay survival of identities).

## What the smoke test does and does not prove

QEMU x86_64 smoke (`tools/test-qemu.ps1`) green = packages install on a real
OpenWRT rootfs, depends resolve, init scripts enable cleanly, LuCI menu loads,
binary links and prints version. It does **not** exercise enrollment, data
plane, DNS interception, tproxy rules, or `ziti0` traffic -- those need a live
controller and JWT, which CI does not have.

## Build commands

`aarch64_cortex-a53` build is now the proven path. Two interchangeable
entry points:

```bash
# Bash (no PowerShell needed)
bash tools/build-sdk.sh -p ziti-edge-tunnel

# PowerShell wrapper (does the same thing)
./tools/build-sdk.ps1 -Package ziti-edge-tunnel
```

Artifacts land in `build/aarch64_cortex-a53/`:
`ziti-edge-tunnel_<ver>_aarch64_cortex-a53.ipk` plus the `llhttp9` runtime
dep. The directory will also contain ~200 unrelated `.ipk`s pulled in by
`make defconfig` (linux-firmware, kmods, etc.) -- ignore those for now;
trimming the defconfig is on the deferred list above.

For the actual GL-BE3600 (IPQ5332), pass the qualcommax SNAPSHOT target
once the SDK URL is known to resolve (the seeded gcc version may be
stale):

```bash
bash tools/build-sdk.sh -p ziti-edge-tunnel -t aarch64_cortex-a53_ipq53xx
```

For cross-target validation in QEMU:

```bash
bash tools/build-sdk.sh -p ziti-edge-tunnel -t x86_64
./tools/test-qemu.ps1 -IpkDir build/x86_64
```
