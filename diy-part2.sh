#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part2.sh
# Description: RTL9617C OpenWrt DIY script part 2（在 .config 加载之后运行，cwd = openwrt 根目录）
#
#   1) 时区 Asia/Shanghai (CST-8)
#   2) 校验 files/www/iptv.m3u8 是否被带入（只校验，不生成）
#
# 本仓库原则：**除下面这两项，其余全部保持 ponwrt 上游默认**。
#   - 不改默认 LAN 地址（上游 192.168.1.1）
#   - 不改主机名（上游 OpenWrt）
#   - 不改主题（ponwrt 用 ImmortalWrt 的 luci feeds，默认已是 argon）
#   - 不加固件版本后缀（保持上游 DISTRIB_DESCRIPTION 原样）
#
# 想改其中任何一项时，在对应位置显式加回改写逻辑即可。

set -euo pipefail

echo "=========================================="
echo "默认值定制：时区与源码兼容补丁 (diy-part2.sh)"
echo "=========================================="

# ---------------------------------------------------------
# 0. 兼容 lyq1996 主树的 Rust Kconfig 约束（openwrt-fttr / luci-app-fttr）
#
# lyq1996/rtl9617c-openwrt 的 include/rust-values.mk 给 RUST_ARCH_DEPENDS
# 追加了 @USE_RUST_TOOLCHAIN，而 feeds/rtl9617c/openwrt-fttr/fttr/Makefile
# 的 DEPENDS 含 $(RUST_ARCH_DEPENDS)。默认未启用 USE_RUST_TOOLCHAIN，
# openwrt-fttr 会被 make defconfig 静默剔除，连带依赖它的 luci-app-fttr 失效。
# 该包实际通过 PKG_BUILD_DEPENDS:=rust/host + 构建环境预装的 cargo 编译，
# 不需要 Kconfig 层的 @USE_RUST_TOOLCHAIN 门槛；crysister 源码无此约束。
# ---------------------------------------------------------
FTTR_PKG_MK="feeds/rtl9617c/openwrt-fttr/fttr/Makefile"
if [ -f "$FTTR_PKG_MK" ] \
   && grep -q '@USE_RUST_TOOLCHAIN' include/rust-values.mk 2>/dev/null \
   && grep -Fq 'DEPENDS:=$(RUST_ARCH_DEPENDS)' "$FTTR_PKG_MK"; then
  sed -i 's/DEPENDS:=\$(RUST_ARCH_DEPENDS)/DEPENDS:=/' "$FTTR_PKG_MK"
  echo "✅ 已移除 openwrt-fttr 对 USE_RUST_TOOLCHAIN 的 Kconfig 约束（lyq1996 兼容）"
fi

# ---------------------------------------------------------
# 0b. 修复 rtl9617c-pon-control 的 Rust sysroot 错位（lyq1996 下必现）
#
# 上游 Makefile 用 RTL9617C_CARGO?= 优先探测 staging_dir/host/bin/cargo，
# 在 lyq1996 主树（带 tools/rust + 工具链缓存）会命中 OpenWrt 自建的
# rustc/cargo；而它随后调用的 `rustup target add ...` 只把 rust-std 装进
# ~/.rustup 的 sysroot，修不到 OpenWrt host rustc 的 sysroot，导致
# cargo 编译报 E0463: can't find crate for `core`。
# 环境准备已装好 rustup + aarch64-unknown-linux-musl，这里固定让该包
# 使用 rustup 的 cargo/rustc，使 RUSTC 与 target 处于同一 sysroot。
# ---------------------------------------------------------
PON_MK="feeds/rtl9617c/rtl9617c-pon-control/Makefile"
RUSTUP_CARGO="${HOME}/.cargo/bin/cargo"
RUSTUP_RUSTC="${HOME}/.cargo/bin/rustc"
if [ -f "$PON_MK" ] && [ -x "$RUSTUP_CARGO" ] && [ -x "${HOME}/.cargo/bin/rustup" ]; then
  RUSTUP_SYSROOT="$("$RUSTUP_RUSTC" --print sysroot 2>/dev/null || true)"
  if [ -n "$RUSTUP_SYSROOT" ] \
     && [ ! -d "$RUSTUP_SYSROOT/lib/rustlib/aarch64-unknown-linux-musl" ]; then
    "${HOME}/.cargo/bin/rustup" target add aarch64-unknown-linux-musl || true
  fi
  if grep -q '^RTL9617C_CARGO?=' "$PON_MK"; then
    sed -i 's|^RTL9617C_CARGO?=.*|RTL9617C_USE_HOST_RUST := 0\nRTL9617C_CARGO := $(HOME)/.cargo/bin/cargo|' "$PON_MK"
    echo "✅ 已固定 rtl9617c-pon-control 使用 rustup 的 cargo/rustc（规避 sysroot 错位）"
  fi
fi

# ---------------------------------------------------------
# 1. 修改 config_generate 的默认值（首次开机生成的 /etc/config/system）
#   只动时区，LAN / 主机名等保持上游。
# ---------------------------------------------------------
CFG="package/base-files/files/bin/config_generate"

if [ -f "$CFG" ]; then
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai"
else
  echo "::warning::未找到 $CFG，跳过默认值修改"
fi

# ---------------------------------------------------------
# 2. 校验 IPTV 列表已随 files/ 带入
#    workflow 在上一步已执行 `mv files openwrt/files`，OpenWrt 构建系统会把
#    files/ 的内容原样覆盖进 rootfs。这里只做存在性与内容校验，出问题早报错。
#    → 最终固件里的路径：/www/iptv.m3u8
#    → 访问地址：http://192.168.1.1/iptv.m3u8
# ---------------------------------------------------------
IPTV="files/www/iptv.m3u8"

if [ -f "$IPTV" ]; then
  if head -n 1 "$IPTV" | grep -q '^#EXTM3U'; then
    echo "✅ IPTV 列表已带入: /www/iptv.m3u8 ($(grep -c '^#EXTINF' "$IPTV") 个频道, $(wc -c < "$IPTV") 字节)"
  else
    echo "::error::$IPTV 首行不是 #EXTM3U，文件可能损坏"
    exit 1
  fi
else
  echo "::warning::files/www/iptv.m3u8 不存在，固件将不含 IPTV 列表"
fi

echo "=========================================="
echo "diy-part2.sh 完成"
echo "=========================================="
