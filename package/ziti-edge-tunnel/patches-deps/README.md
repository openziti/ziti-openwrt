# Patches against CMake-fetched dependencies

`patches/` is applied by OpenWRT's build system to the unpacked `ziti-tunnel-sdk-c` tree. The trees here are
different: `ziti-sdk-c` and `tlsuv` are pulled by CMake `FetchContent` and do not exist on disk until
`Build/Configure/Default` has run. The Makefile applies these afterwards instead.

Pinned versions these were verified against (`ziti-tunnel-sdk-c` 1.18.1):

| tree | version | where it lands |
|---|---|---|
| `ziti-sdk-c` | 1.18.1 (`ZITI_SDK_VERSION` in the ZET CMakeLists) | `$(PKG_BUILD_DIR)/_deps/ziti-sdk-c-src` |
| `tlsuv` | v0.41.4 (`tlsuv_VERSION` in the ziti-sdk-c CMakeLists) | `$(PKG_BUILD_DIR)/_deps/tlsuv-src` |

Every apply is followed by a `grep` for a line the patch introduces, so a dependency bump that silently moves
the code fails the build instead of quietly dropping the fix.

## Provenance

These five patches were written by the `openwrt-ziti-stack` project
(<https://github.com/pipzic/openwrt-ziti-stack>, Apache-2.0, a fork of this repo) and are reused verbatim so
they stay easy to re-sync. The reasoning behind each is recorded in `docs/lessons-learned.md`.
