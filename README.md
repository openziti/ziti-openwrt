# ziti-openwrt

### Your TV cannot run a zero-trust client. Your router can.

Neither can the printer, the NAS, the camera, the thermostat, the games console, the guest who just asked for
the wifi password, or the work laptop you are not allowed to install anything on. That is most of a real
network, and it is why so many networks still have the old shape in the middle of them: a VPN box with a port
open to the internet, one credential everybody shares, and a tunnel into everything for anyone who gets in.

**Put the identity on the router instead.** ziti-openwrt brings zero trust network access (ZTNA) to OpenWRT
through [OpenZiti](https://netfoundry.io/docs/openziti). Enroll the router once and every device behind it can
reach the services that identity is allowed, with nothing installed on any of them.

- **Nothing listens.** No port forward, no public endpoint, no VPN server to run and patch. The router dials
  out like any other client, so there is no front door to find.
- **Why give a device the network when all it needs is a service?** Policy names the services an identity may
  reach, one at a time. A compromised camera is a compromised camera, not a foothold on everything else.
- **Full or split tunnel, as a setting.** Split sends your Ziti services over the overlay and everything else
  straight out. Full sends all of it, so the whole network egresses from wherever your exit identity lives
  rather than from the network you happen to be sitting on.
- **The tunnel going down does not take the internet with it.** Put a VPN on a router and you have made every
  device depend on it. A watchdog here proves the tunnel is carrying traffic before it closes the direct path,
  and restores that path the moment the tunnel stops answering. It fails open, never closed.

Worth being plain about where the boundary sits: the **router** holds the identity, so the overlay authorizes
the router, not each device behind it. Everything on the LAN shares that identity's services. Where a device
can run its own OpenZiti client, give it one -- it will be authorized in its own right. This is for everything
that cannot.

Three packages, a signed opkg feed, and a LuCI app to enroll identities and watch it run:

- `ziti-edge-tunnel` (C tunneler) + `llhttp9` runtime dep
- `ziti-router` (Go router)
- `luci-app-ziti` (web UI)

## Compatibility

| Package | Where it runs |
|---|---|
| `ziti-router` | `aarch64_cortex-a53`, `aarch64_cortex-a53_neon-vfpv4`, `x86_64` on OpenWRT 23.05.x (static binary, no deps) |
| `luci-app-ziti` | Any OpenWRT 23.05.x with luci-base (architecture-independent) |
| `ziti-edge-tunnel` + `llhttp9` | The three above, plus `arm_cortex-a7_neon-vfpv4` and `mipsel_24kc` (both experimental) |

See [`docs/compatibility.md`](docs/compatibility.md) for the full matrix and how to add new targets.

## Install

The signed public feed is at **https://openziti.io/ziti-openwrt**, and its landing page will
give you the exact commands for your architecture. End users: see
[`docs/installing.md`](docs/installing.md). GL.iNet QSDK users:
[`docs/install-gl-inet.md`](docs/install-gl-inet.md).

## Build

```bash
bash tools/build-sdk.sh -p ziti-edge-tunnel
```

Builds via the OpenWRT 23.05.5 SDK in Docker. Output is a per-target `.ipk` under `build/<target>/`.
For ziti-router, run `bash tools/build-ziti-router.sh` first to produce the static Go binary.

## Publish a signed feed

The repo includes a GitHub Actions workflow (`.github/workflows/publish-feed.yml`) that builds
all packages, signs the feed with usign, and deploys to GitHub Pages. See
[`docs/feed-publishing-setup.md`](docs/feed-publishing-setup.md) for the one-time maintainer setup.

## Layout

```
.github/workflows/   CI: build matrix, sign, deploy
package/             opkg packages
  ziti-edge-tunnel/  C, dynamically linked
  ziti-router/       Go, statically linked
  luci-app-ziti/     LuCI app, arch-independent
  llhttp/            ZET runtime dep
  stc/               ZET build dep
tools/               build, repack, publish (bash + PowerShell wrappers)
docs/                guides, design notes, run reports
```

## License

Apache-2.0. Same as upstream OpenZiti.
