# OpenWRT backlog

Working backlog for the GL-BE3600 travel router effort. One item at a time. Opened 2026-12-10, consolidating open
questions carried across the handoffs of 2026-11-28 (x2), 2026-12-01 and 2026-12-08. Status refreshed 2026-12-10
12:05 EST. B4, D1-D4, F1, F2 and the Reference section refreshed 2026-12-21.

Status values: `open` (needs a decision), `ready` (decided, not started), `done`, `dropped` (decided against).

## Standing goal

> When this is done I want to confirm. I should be able to connect to a new wifi network, operate in full tunnel
> mode and be good.

The router is going to someone else, who will take it to an unfamiliar network, with neither of us able to reach it
there. Known risks for that handover: captive-portal networks, a fall-open killing remote access, and LAN subnet
collision since this router hands out `192.168.8.x`.

## A. The watchdog work

| # | Item | Status |
|---|---|---|
| A1 | Shape of the redesign: keep ZET running and divert by routing table, or keep killing ZET and only improve the retry? Decided: routing table. Step 1, the bypass mechanism plus `fall_open()` rewiring, is applied to `package/ziti-edge-tunnel/files/usr/libexec/ziti-boot-guard`. | done |
| A2 | Step 2: `cmd_watchdog` lifts the bypass on recovery, never re-enters `fall_open` while already bypassed, probes bound to ziti0's address so the 9919 exemption is used, re-copies the table when the uplink moves, and drops a bypass with no tunnel left to guard. Deployed in `1.18.1-6`. Still UNEXERCISED: the device is in split mode with no wildcard routes, so the bypass path has never actually run. Proving it needs full-tunnel mode, which is the disruptive C2 test. | done |
| A3 | Stop the retry loop so the connection stops dropping for about 55 s every 20 minutes. Done by setting `ziti.main.watchdog_retry='0'` on the device. A1 removes the underlying conflict, so the retry can be re-enabled once A2 lands. | done |
| A4 | `fall_open()` must strip ZET's resolver line from `/etc/resolv.conf`. Solved structurally instead: ZET is now built to write that line to `/var/run/ziti-edge-tunnel/resolv.conf`, so it never touches the shared file and there is nothing to strip on any path. Confirmed on the device -- `/etc/resolv.conf` no longer lists `100.64.0.2`. | done |

### The routing-table bypass, in full

What we did before A1: `egress_ok()` fails three times, then `fall_open()` runs `snapshot_log`, `$INIT stop` (ZET
dies), `flush_wildcard_routes` (delete `0.0.0.0/1` and `128.0.0.0/1` from `main`), and `ensure_lan_wan`. Recovery is
the backoff in `cmd_watchdog` restarting ZET later. Killing ZET also kills the overlay SSH service, the only remote
way in, at the exact moment something has gone wrong.

What A1 step 1 does instead, adapted from pipzic r14. Never stop ZET. Divert with one routing rule.

1. Build a bypass table, **9920**. Contents are a copy of `main` with every route whose `dev` is `ziti0` removed. It
   keeps `default via <uplink gw> dev sta1`, the LAN link route and the controller `/32` pins, and drops the two `/1`
   wildcards. Not 9910: that is GL firmware's own VPN direct table, which `clean_local_direct_route()` flushes.
2. Terminate it. Append `unreachable default metric 32765` as the last entry. If the copy ever comes out without a
   real default, traffic gets an instant ICMP unreachable rather than silently falling through into `main` and back
   into the dead tunnel. `bypass_on()` refuses to activate at all in that case and hands back to the old tear-down.
3. Fall open is one command: `ip rule add from all lookup 9920 priority 9920`. Priority 9920 sits above `main` at
   32766, so every packet consults the bypass first. Atomic, no route churn.
4. A second rule at priority **9919**, `from <ziti0 addr> lookup main`, is installed first, so the watchdog's own
   recovery probe still goes through the tunnel while everything else takes the bypass.
5. Recover is one command: delete those rules. No process restart, no re-enrollment, no backoff. That is A2.
6. Keep the table fresh. Refill on a netifd hotplug when the uplink changes, because a stale gateway in table 9920 is
   itself a black-hole. The terminal `unreachable` bounds the damage while the refill happens. Not written yet.

What it buys:

- Overlay SSH survives a fall-open. That is the handover blocker and the whole reason to do this.
- The dead-resolver stall disappears, because ZET never stops, so `100.64.0.2` never goes dead.
- Commit `3c053be` (the retry) becomes largely dead code. There is nothing to restart.
- It pairs with the B-list item "fabric probes instead of exit probes". Today `egress_ok()` curls `1.1.1.1` through
  the tunnel, so a healthy fabric with a sick exit reads as total failure.

## B. The package change, built but unapplied

Built in `scratch-deps/proposed/`, verified by dry run against our exact pins (ZET 1.18.1, ziti-sdk-c 1.18.1,
tlsuv v0.41.4). Not applied, not reviewed, not built in the SDK.

| # | Item | Status |
|---|---|---|
| B1 | Apply the `mercurius.yaml` fix: model to `gpt-6.2-sol`, `review_context` recast for this repo. Applied 2026-12-10. The file is gitignored, so it is local-only and not in any commit. The mercurius MCP server is still refusing connections. | done |
| B2 | Keep `030-libuv-before-1.50.patch`, or drop it until 25.12 work starts? Kept, and it is load-bearing rather than optional: 23.05 ships libuv 1.48, which has no `uv_thread_setname`. | done |
| B3 | Run `bash tools/build-sdk.sh -p ziti-edge-tunnel -t aarch64_cortex-a53` once applied. Built `1.18.1-6`; every `grep` assertion held. Note `downloads.openwrt.org` now 503s on the 23.05.5 SDK, so pass `-u` with the `archive.openwrt.org` URL. | done |
| B4 | OpenWRT 23.05 is end of life, and the project still pins the 23.05.5 SDK. The 503 in B3 is the first symptom: the SDK is already moving to the archive. Moving to 24.10 is real work, not a URL bump. 24.10 ships libopenssl 3.2 against 23.05's 3.0 (see `docs/compatibility.md`), so a 24.10 build is a separate ABI and needs its own feed subtree rather than replacing the 23.05 one, since GL QSDK firmware stays close to 23.05 userspace. What would have to change: the SDK URLs and gcc seed in `tools/build-sdk.sh` and `tools/build-sdk.ps1`, the target matrix in `.github/workflows/publish-feed.yml`, a recheck of every patch under `package/ziti-edge-tunnel/` (B2's libuv patch exists only because 23.05 ships libuv 1.48), the feed layout, and the release-line section of `docs/compatibility.md`. Evidence it is tractable: the NetFoundry-CSE fork already builds against the 24.10.5 SDK with ZET 1.22.1, linking OpenSSL, libsodium and libuv statically, which sidesteps the libopenssl ABI question at the cost of binary size. Not decided: dynamic per-release-line builds versus static linking. | open |

## C. The root cause, never solved

`internet-exit-svc` connects and carries no data.

| # | Item | Status |
|---|---|---|
| C1 | Chase the `internet-exit-svc` data path on sg3. The host is confirmed up: `ClintSG3` is connected and the service has a live terminator `6NMgMks6OS8fDeKrZ0Ltoj`, so only the data path is left. Dropped 2026-12-10 at the user's direction; `ssh sg3.atrium` is refused anyway. | dropped |
| C2 | Run the local isolation test: raise `watchdog_fails` to 20, start ZET, dial `normal-user-01.svc.0.ziti`, restore. It does interrupt LAN internet, so it must not run during a work day. Deferred to an evening or weekend window. Now also the only way to exercise the A2 bypass path. | ready |

## D. Docs backlog, awaiting approval since 2026-11-28

| # | Item | Status |
|---|---|---|
| D1 | Write the `cmp-pipzic` findings into `docs/lessons-learned.md`. Written 2026-12-21 as "What a second OpenWRT Ziti stack taught us", from the ranked adopt list below and the A1 design. The `cmp-pipzic/` scratch directory itself was not available when this was written, so anything that lived only there and not in this backlog is still missing. | done |
| D2 | Apply two doc corrections narrowing the "split mode, no gate" claim to preflight/verify only, in `docs/integration-notes.md` and `docs/travel-router-buildlog.md`. Done 2026-12-21. | done |
| D3 | Write up Incident 5, the fall-open. The `firmware-upgrade-recovery-docs` branch was already merged (PR #19), so it was written into `docs/travel-router-buildlog.md` on this branch instead, as "Incident 5: a fall-open that took the only way in down with it". Move it if a separate incident doc appears. | done |
| D4 | Write the L2 evaluation into `docs/integration-notes.md` as a deferred item, recording that ICMP is not a goal. Done 2026-12-21. | done |
| D5 | Clarify the ICMP goal. Answered 2026-12-10: ping against Ziti services is not wanted, so neither reason to adopt L2 stands. L2 stays off the travel router; D4 records why. | done |

## E. Device checks, unblocked now that the router is online

| # | Item | Status |
|---|---|---|
| E1 | Run the deferred `100.64.0.0/10` dnsmasq rebind test, before moving the Ziti DNS range to `198.18.0.0/16`. | ready |
| E2 | GoodCloud residual checks: whether the device was ever linked, and the 2026-11-20/21 IoC window. | open |
| E3 | For the handover, the `192.168.8.x` LAN collision. Moved to `192.168.63.0/24` on 2026-12-10. `192.168.8.1/24` is still held as a SECONDARY address on `br-lan` so stale leases keep working; dropping it is the remaining step, and leaving it indefinitely quietly undoes the change. | ready |
| E4 | Deploy whatever lands to the router. `ziti-edge-tunnel 1.18.1-6` installed 2026-12-10, replacing the hot-patched files. `luci-app-ziti` is still `0.1.0-3` with hot-patched files and is the remaining half. | ready |

## F. Remote manageability, the current thread

The goal: ZET always running, overlay SSH always reachable, so the router can be handed to anyone and still be
managed remotely when it misbehaves.

| # | Item | Status |
|---|---|---|
| F1 | Reach the router from the desktop over the overlay. Built and live as the fleet service `travel-routers.ssh`. Proven end to end on 2026-12-21: `ssh root@PPTR1.travel-routers.ssh` from the desktop lands on the router. The desktop-side blocker (identity `cdhome` disabled in ZDEW) is gone. The only part still open is retiring the old `glinet.ssh` service. | ready |
| F2 | Keep ZET running permanently. The blocker was controller-side, not UCI: policy `internet-dial` granted `#internet-services` to `#travel-clients` and the identity's only attribute was `travel-clients`. Removed it, so no wildcard routes, so `wildcard_active` never trips. Stable since 08:47. Restore full tunnel with `ziti edge update identity pptr1 --role-attributes travel-routers,travel-clients` (the identity is lowercase since the 2026-12-21 controller rebuild; see Reference). | done |
| F3 | Front-panel screen: show OpenZiti status to a non-developer. The extension point is `/usr/lib/oui-httpd/rpc/`, which is writable and already carries a plain-Lua `tailscale` module. The open part is `/usr/lib/oui-httpd/rpc/vpn-client`, 81 KB of Lua 5.1 bytecode, which the screen actually calls: if its supplier list is data-driven the integration is clean, if hard-coded we must shadow a file firmware updates replace. Decompiled 2026-12-10: the supplier list is HARD-CODED to wireguard and openvpn, and `get_connection_methods()` explicitly excludes other VPNs, so registering an rpc module achieves nothing. The one remaining opening, a UCI `route_policy` rule, is also closed: `/etc/hotplug.d/iface/99-vpn-client` runs `rtp2.sh` on every ifup/ifdown, so such a rule would be absorbed into GL's fwmark framework -- the coupling to closed firmware that was already ruled out. | dropped |

## Reference

- Branch `claude/guard-fixes`, branched from `b1b297d`, is on the hub. Not pushed to origin.
- Device identity is now `pptr1` (lowercase), id `wzaiF7W4Q`. The controller it was on before (`PPTR1`, id
  `bwVvlSO7b`, ziti v2.0.0) no longer exists. It was rebuilt on 2026-12-21 at the same URL
  (`https://ec2-3-18-113-172.us-east-2.compute.amazonaws.com:8441`) and now runs ziti v2.0.9. The rebuild and
  re-enrollment steps are in `docs/controller-rebuild-and-enroll.md`.
- Identity names in a fleet must be lowercase. The client lowercases the hostname it dials, so a service addressed
  as `<identity>.travel-routers.ssh` looks for a terminator named after the lowercased identity. An identity named
  `PPTR1` never matches; `pptr1` does. That is also why `ssh root@PPTR1.travel-routers.ssh` still works as typed.
- pipzic `openwrt-ziti-stack` master is `4c9f361` (r32, 2026-11-23). No newer upstream work.
- Ranked adopt list from the pipzic comparison: (1) keep ZET alive on fall-open and bypass by routing table,
  (2) fabric probes instead of internet probes, (3) `198.18.0.0/16` DNS range, (4) a `patches/` mechanism plus the
  `TCP_USER_TIMEOUT` and syslog patches, (5) retire `/etc/hosts` pinning for `ziti-fabric.conf` dnsmasq rules,
  (6) drop full/split modes entirely.
