#
# Copyright (C) 2026 OpenZiti contributors
#
# This is free software, licensed under the Apache License, Version 2.0.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=ziti-edge-tunnel
PKG_VERSION:=1.18.1
PKG_RELEASE:=9

PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/openziti/ziti-tunnel-sdk-c/tar.gz/refs/tags/v$(PKG_VERSION)?
PKG_SOURCE_SUBDIR:=ziti-tunnel-sdk-c-$(PKG_VERSION)
# sha256 of the codeload source tarball at refs/tags/v$(PKG_VERSION).
PKG_HASH:=9f780b7d46da7467941f800966a39a634b65b02bc36bfb953ffd3784ca6659ff

PKG_MAINTAINER:=OpenZiti contributors <developers@openziti.org>
PKG_LICENSE:=Apache-2.0
PKG_LICENSE_FILES:=LICENSE

PKG_BUILD_DIR:=$(BUILD_DIR)/ziti-tunnel-sdk-c-$(PKG_VERSION)
PKG_BUILD_PARALLEL:=1
PKG_USE_MIPS16:=0

# Build-only dep: tlsuv (vendored inside ZET) calls find_package(llhttp).
# llhttp lives as a sibling package in this feed; this declaration causes
# the SDK to build+stage it before our cmake configure runs.
PKG_BUILD_DEPENDS:=llhttp stc

CMAKE_INSTALL:=1

include $(INCLUDE_DIR)/package.mk
include $(INCLUDE_DIR)/cmake.mk

define Package/ziti-edge-tunnel
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=VPN
  TITLE:=OpenZiti edge tunneler (ZET)
  URL:=https://openziti.io/
  DEPENDS:=+libuv +libopenssl +zlib +libjson-c +libsodium +libprotobuf-c +libpcap +llhttp +libatomic +kmod-tun +ip-full +ca-bundle +curl
endef

define Package/ziti-edge-tunnel/description
  ziti-edge-tunnel is the C tunneler from openziti/ziti-tunnel-sdk-c.
  It hosts and dials OpenZiti services and exposes them locally via a tun
  device, providing transparent zero-trust connectivity. State and enrolled
  identities live under /etc/ziti/ on overlay so they survive reboots.
endef

define Package/ziti-edge-tunnel/conffiles
/etc/config/ziti
/etc/ziti/identities/
endef

# Favor system libs over the upstream's vendored copies. Build only the
# tunneler binary, not tests/samples. TLSUV_TLSLIB selects the TLS backend;
# we pick openssl because OpenWRT's mbedtls is built without debug
# symbols (e.g. mbedtls_debug_set_threshold) that tlsuv's mbedtls engine
# references unconditionally -- causing link errors. Community NetFoundry
# scripts also use openssl for the same reason. Footprint hit is
# acceptable on aarch64/x86_64 targets we support.
#
# GIT_VERSION carries the -0-g0000000 suffix on purpose. Upstream parses it with
# a `git describe --long` regex -- tag, commit count, g-prefixed hash -- and a
# bare tag does not match, after which the fallback concatenates and the binary
# reports its version as "v1.18.1.v1.18.1". We build from a release tarball with
# no git history, so a commit count of zero is the honest answer.
CMAKE_OPTIONS += \
	-DCMAKE_BUILD_TYPE=Release \
	-DTLSUV_TLSLIB=openssl \
	-DUSE_OPENSSL=ON \
	-DUSE_MBEDTLS=OFF \
	-DBUILD_DIST_PACKAGES=OFF \
	-DBUILD_TESTS=OFF \
	-DEXCLUDE_PROGRAMS=OFF \
	-DHAVE_LIBUV=ON \
	-DHAVE_LIBSODIUM=ON \
	-DZITI_TUNNEL_BUILD_TESTS=OFF \
	-DDISABLE_SEMVER_VERIFICATION=ON \
	-DGIT_VERSION=v$(PKG_VERSION)-0-g0000000 \
	-DPROJECT_SEMVER=$(PKG_VERSION) \
	-Dunofficial-sodium_DIR=$(PKG_BUILD_DIR)/.cmake-shims/unofficial-sodium \
	-DDISABLE_LIBSYSTEMD_FEATURE=ON

# Keep the tunneler out of the shared /etc/resolv.conf. With no resolver helper
# present ZET appends its own nameserver there, and a stopped tunnel then leaves
# the box pointed at a dead resolver -- a general DNS outage, which this package
# must never cause. Redirect the write to a private runtime file and point the
# two helper paths at a name that does not exist so neither is picked. All three
# are #ifndef-guarded in netif_driver/linux/resolvers.h, so -D overrides them.
# The escaping carries the quotes through both the shell and CMake.
TARGET_CFLAGS += \
	-DRESOLV_CONF_FILE=\\\"/var/run/ziti-edge-tunnel/resolv.conf\\\" \
	-DRESOLVCONF=\\\"/var/run/ziti-edge-tunnel/no-resolver-helper\\\" \
	-DBUSCTL=\\\"/var/run/ziti-edge-tunnel/no-resolver-helper\\\"

# Apply a patch only if it is not already applied. A configure run that failed
# part way leaves its patches in place, and the retry must not stack them. The
# test uses --force rather than --batch: --batch mistakes an unapplied patch for
# a reversed one and reports success.
ziti_apply_patch = patch --force -R --dry-run -d $(1) -p1 < $(2) >/dev/null 2>&1 || \
	patch --batch --forward -d $(1) -p1 < $(2)

# ziti-sdk-c and tlsuv are fetched by CMake, so they exist on disk only after
# the configure step runs. Each apply below is followed by a grep for a line the
# patch adds: a dependency bump that moves this code must break the build rather
# than drop the fix in silence.
# Drop the vcpkg-name shim into the source tree before cmake configure
# runs. It re-exports OpenWRT's libsodium under the "unofficial-sodium"
# CMake target name that ziti-sdk-c expects.
define Build/Configure
	mkdir -p $(PKG_BUILD_DIR)/.cmake-shims/unofficial-sodium
	$(CP) ./files/cmake-shims/unofficial-sodium/unofficial-sodiumConfig.cmake \
		$(PKG_BUILD_DIR)/.cmake-shims/unofficial-sodium/
	$(call Build/Configure/Default)
	$(call ziti_apply_patch,$(PKG_BUILD_DIR)/_deps/ziti-sdk-c-src,./patches-deps/ziti-sdk-c/010-closed-connection-debug.patch)
	grep -Fqx '        CONN_LOG(DEBUG, "inbound data on closed connection");' \
		$(PKG_BUILD_DIR)/_deps/ziti-sdk-c-src/library/connect.c
	$(call ziti_apply_patch,$(PKG_BUILD_DIR)/_deps/ziti-sdk-c-src,./patches-deps/ziti-sdk-c/020-unknown-connection-data-debug.patch)
	grep -Fqx '                if (has_conn_id && ct == ContentTypeData) {' \
		$(PKG_BUILD_DIR)/_deps/ziti-sdk-c-src/library/channel.c
	$(call ziti_apply_patch,$(PKG_BUILD_DIR)/_deps/ziti-sdk-c-src,./patches-deps/ziti-sdk-c/030-libuv-before-1.50.patch)
	grep -Fqx '#if UV_VERSION_HEX >= 0x013200' \
		$(PKG_BUILD_DIR)/_deps/ziti-sdk-c-src/library/zitilib/daemon.c
	$(call ziti_apply_patch,$(PKG_BUILD_DIR)/_deps/tlsuv-src,./patches-deps/tlsuv/010-controller-user-timeout.patch)
	grep -Fqx '        setsockopt(sock, IPPROTO_TCP, TCP_USER_TIMEOUT, (const void *) &user_timeout_ms, sizeof(user_timeout_ms));' \
		$(PKG_BUILD_DIR)/_deps/tlsuv-src/src/http.c
endef

# The upstream tree installs the binary as ziti-edge-tunnel under bin/.
define Package/ziti-edge-tunnel/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_INSTALL_DIR)/usr/bin/ziti-edge-tunnel $(1)/usr/bin/ziti-edge-tunnel

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/ziti-edge-tunnel $(1)/etc/init.d/ziti-edge-tunnel
	$(INSTALL_BIN) ./files/etc/init.d/ziti-guard $(1)/etc/init.d/ziti-guard

	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_BIN) ./files/usr/libexec/ziti-boot-guard $(1)/usr/libexec/ziti-boot-guard

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/ziti $(1)/etc/config/ziti

	$(INSTALL_DIR) $(1)/etc/ziti
	$(INSTALL_DIR) $(1)/etc/ziti/identities
endef

define Package/ziti-edge-tunnel/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
# Full mode removes lan->wan forwarding while the watchdog is running. Taking
# the package away takes the watchdog with it, so the direct path has to come
# back first: otherwise the router is left with /1 routes into a tunnel that no
# longer exists and no forwarding, which is the one outcome this package is
# written to prevent. Runs before the default prerm stops the services. The
# watchdog goes first so it cannot react to the tunnel stopping, then the
# tunnel, so that no /1 route is left and open-direct also lifts any fall-open
# bypass: with the watchdog gone nothing would refresh that table, and the next
# uplink change would leave it pointing at a gateway that is no longer there.
[ -x /etc/init.d/ziti-guard ] && /etc/init.d/ziti-guard stop 2>/dev/null
[ -x /etc/init.d/ziti-edge-tunnel ] && /etc/init.d/ziti-edge-tunnel stop 2>/dev/null
[ -x /usr/libexec/ziti-boot-guard ] && /usr/libexec/ziti-boot-guard open-direct 2>/dev/null
exit 0
endef

define Package/ziti-edge-tunnel/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
chmod 0700 /etc/ziti/identities 2>/dev/null

# Always-on resilience watchdog: enable + start so full-tunnel mode can never
# black-hole the wifi indefinitely (it falls open when the tunnel stops carrying
# data). Safe in split mode / when ZET is stopped (it idles).
if [ -x /etc/init.d/ziti-guard ]; then
	/etc/init.d/ziti-guard enable 2>/dev/null
	/etc/init.d/ziti-guard start 2>/dev/null
fi

# Create the 'ziti' system group if missing. ZET expects it to exist
# for its IPC socket server (`tunnel_status` etc); without it the
# server is disabled and the LuCI Status tab cannot query live state.
# BusyBox lacks groupadd, so append to /etc/group directly using a
# free system-range gid.
if ! grep -q '^ziti:' /etc/group; then
	gid=900
	while grep -q ":$${gid}:" /etc/group; do
		gid=$$((gid + 1))
		[ $${gid} -ge 1000 ] && break
	done
	echo "ziti:x:$${gid}:" >> /etc/group
fi

exit 0
endef

$(eval $(call BuildPackage,ziti-edge-tunnel))
