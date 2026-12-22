# Controller rebuild and LuCI enrollment (cdaws / PPTR1)

What happened to the test controller on 2026-12-18, how it was rebuilt on 2026-12-21, the overlay objects that had to
be recreated, and how PPTR1 was re-enrolled through this project's own LuCI Identities page. Read the lowercase
identity rule in section 3 before you create a single identity.

Rig: a GL.iNet GL-BE3600 named `PPTR1` running ZET (ziti-edge-tunnel) 1.18.1, controller on an EC2 box reachable as
`cdaws`.

---

## 1. The controller rebuild

On 2026-12-18 a cleanup removed `ziti-controller.service`, `ziti-router.service`, `/opt/openziti` and the whole
`~/.ziti` tree, including `db/ctrl.db`. Nothing listened on 8441 afterwards. The overlay looked like a missing
policy, but the controller was simply gone. No usable database backup survived, so it was rebuilt from scratch on
2026-12-21 at the same URL. No doc or UCI change was needed on the device side.

| Item | Value |
|---|---|
| ziti version | v2.0.9, binary at `~/.ziti/bin/ziti` |
| Quickstart home | `~/.ziti/quickstart/cdaws` (permanent) |
| Admin password | `admin.pw` in the quickstart home, mode 0600 |
| Controller | port **8441** |
| Edge router | integrated `router-instance-1`, port **8442** |
| Security group | `sg-0a51b423668a32ac4` |
| Service unit | `ziti-quickstart.service` (`User=ubuntu`, `Restart=always`, enabled) |
| Flags | all in `~/.ziti/quickstart/cdaws/run-quickstart.sh`, which the unit runs |

The security group already opened 80, 443, 6000-12000/tcp and 8383/udp to the world, so 8441 and 8442 were allowed
with no change. SSH is restricted to 7 source IPs.

Check it came back:

```sh
systemctl status ziti-quickstart.service
ss -ltn | grep -E ':844[12]'          # both ports listening
```

`run-quickstart.sh` is the whole of it. The systemd unit is glue; every flag lives here:

```sh
#!/bin/sh
set -eu

HOME_DIR=/home/ubuntu/.ziti/quickstart/cdaws
CTRL_ADDR=ec2-3-18-113-172.us-east-2.compute.amazonaws.com

exec /home/ubuntu/.ziti/bin/ziti edge quickstart \
  --home "$HOME_DIR" \
  --ctrl-address "$CTRL_ADDR" \
  --ctrl-port 8441 \
  --router-address "$CTRL_ADDR" \
  --router-port 8442 \
  --username admin \
  --password "$(cat "$HOME_DIR/admin.pw")"
```

`--home` is what makes this permanent: without it the quickstart puts its state in a temporary directory and the
network evaporates on restart.

The database is the only state. Take a copy of `db/ctrl.db` before you do any cleanup on that box again.

---

## 2. The overlay objects

Everything below is gone with the database and must be recreated after a rebuild. Log in first
(`ziti edge login`, password from `admin.pw`). The recipe style follows `docs/full-tunnel-travel-router.md` section 2;
see `docs/ziti-cli-reference.md` for the CLI basics.

| Kind | Name | Notes |
|---|---|---|
| config | `travel-ssh-intercept` | `intercept.v1`, tcp, `*.travel-routers.ssh`, port 22, dial identity `$dst_hostname` |
| config | `travel-ssh-host` | `host.v1`, tcp `127.0.0.1:22`, listen identity `$tunneler_id.name.travel-routers.ssh` |
| service | `travel-routers.ssh` | attribute `travel-ssh-services` |
| identity | `pptr1` (id `wzaiF7W4Q`) | attribute `travel-routers`, binds |
| identity | `cdhome` (id `y91DFqW4M`) | attribute `travel-admins`, dials |
| policies | `travel-ssh-bind`, `travel-ssh-dial`, `travel-erp`, `travel-serp` | see below |

The ids will differ after a rebuild; they are listed so old logs can be matched.

```sh
ZITI=/home/ubuntu/.ziti/bin/ziti
HOME_DIR=/home/ubuntu/.ziti/quickstart/cdaws
CTRL=https://ec2-3-18-113-172.us-east-2.compute.amazonaws.com:8441

"$ZITI" edge login "$CTRL" -u admin -p "$(cat "$HOME_DIR/admin.pw")" -y

# 2.1 Configs. The two identity expressions are the whole trick, see section 3.
"$ZITI" edge create config travel-ssh-intercept intercept.v1 \
  '{"protocols":["tcp"],"addresses":["*.travel-routers.ssh"],"portRanges":[{"low":22,"high":22}],"dialOptions":{"identity":"$dst_hostname"}}'
"$ZITI" edge create config travel-ssh-host host.v1 \
  '{"protocol":"tcp","address":"127.0.0.1","port":22,"listenOptions":{"identity":"$tunneler_id.name.travel-routers.ssh"}}'

# 2.2 Service
"$ZITI" edge create service travel-routers.ssh \
  -c travel-ssh-intercept,travel-ssh-host -a travel-ssh-services

# 2.3 Identities. NAMES MUST BE LOWERCASE (section 3).
"$ZITI" edge create identity pptr1  -a travel-routers -o "$HOME_DIR/pptr1.jwt"
"$ZITI" edge create identity cdhome -a travel-admins  -o "$HOME_DIR/cdhome.jwt"

# 2.4 Policies
"$ZITI" edge create service-policy travel-ssh-bind Bind \
  --service-roles '#travel-ssh-services' --identity-roles '#travel-routers' --semantic AnyOf
"$ZITI" edge create service-policy travel-ssh-dial Dial \
  --service-roles '#travel-ssh-services' --identity-roles '#travel-admins' --semantic AnyOf
"$ZITI" edge create edge-router-policy travel-erp \
  --identity-roles '#travel-routers,#travel-admins' --edge-router-roles '#all'
"$ZITI" edge create service-edge-router-policy travel-serp \
  --service-roles '#travel-ssh-services' --edge-router-roles '#all'
```

`travel-erp` and `travel-serp` are the edge-router policy and the service-edge-router policy. With one integrated
router, `#all` on the edge-router side is the right answer; a real fleet would name the routers.

The first run of this recipe used neither identity expression: the host config was plain
`"identity":"$tunneler_id.name"` and the intercept had no `dialOptions` at all. That combination hosts a terminator
under an instanceId the dial never names, so the intercepted TCP connect is refused with nothing useful in the log.
Section 3 is the other half of the same bug. Create the configs with both expressions from the start and you skip
both.

Check:

```sh
ziti edge policy-advisor services -q
```

---

## 3. Identity names must be lowercase

**Identity names in a fleet must be LOWERCASE.** The dialing client lowercases the hostname it dials, so a terminator
registered as `PPTR1.travel-routers.ssh` is never matched. The controller logs:

```
service ... has no terminators for instanceId pptr1.travel-routers.ssh
```

and `ssh root@pptr1.travel-routers.ssh` fails even though the router is online and bound. This looked exactly like a
missing policy and cost time. Renaming the controller identity to `pptr1` fixed it instantly.

The on-device file is still `/etc/ziti/identities/PPTR1.json`. That does not matter: the terminator takes its name from
the controller identity (`$tunneler_id.name`), not from the filename.

---

## 4. Enrolling through the LuCI Identities page

The old `PPTR1` identity belonged to the dead controller, so it was deleted and the router enrolled afresh from a `.jwt`
using this project's own page. Create the `.jwt` first (`ziti edge create identity ... -o pptr1.jwt`, section 2.3, or
`ziti edge create enrollment ott` for an existing identity; the latter invocation is not captured).

1. Open `http://192.168.8.1:8080/cgi-bin/luci` (see gotcha 1). Go to **Services -> OpenZiti -> Identities**.
2. Delete the stale identity.
3. Use the page's file picker to choose the `.jwt` and enroll.
4. The identity appears in the list. Confirm on the controller that `pptr1` shows an enrolled identity and a terminator
   for `travel-routers.ssh`.

### Gotcha 1: use `:8080`, not `:80`

On GL firmware `http://192.168.8.1:8080/cgi-bin/luci` is the working entry point. GL's nginx serves the LuCI pages on
`:80` as well, but has no `/ubus` location, so every RPC call from a page loaded there fails with
"No related RPC reply". See also `docs/install-gl-inet.md`, "Where the LuCI UI actually lives".

### Gotcha 2: `-32000: Object not found`

rpcd only scans `/usr/libexec/rpcd/` at startup, so it has not seen the backend. Fix:

```sh
/etc/init.d/rpcd restart
rm -f /tmp/luci-indexcache.*
ubus list | grep ziti          # should list ziti and its sub-objects
```

Then hard-reload the page.

### Known limitation: ZET does not watch its identity directory

ZET reads `--identity-dir` once at start and does not watch it, so an identity enrolled while it runs is not loaded
until ZET restarts. The branch now restarts ZET at the end of the enroll RPC, so the page works as expected.

The upstream `add` IPC command, which should load a new identity without a restart, is rejected by the shipped 1.18.1
build with:

```
identity file invalid. not within the configuration directory
```

That is unresolved. Until it is, the restart stays.

If you enroll from the CLI instead, restart by hand: `/etc/init.d/ziti-edge-tunnel restart`.
