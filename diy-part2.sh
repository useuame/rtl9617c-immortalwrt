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
echo "默认值定制：时区 (diy-part2.sh)"
echo "=========================================="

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

# ---------------------------------------------------------
# 3. 让 rust 包在编译期允许联网获取 crates
#    shadowsocks-rust 1.25.0 的 Cargo.lock 新增了 bloomfilter，
#    而 include/rust-package.mk 默认给 cargo 传 --offline，
#    离线缓存里没有该 crate 时直接报
#    error: no matching package named bloomfilter found。
#    这里清空 CARGO_PKG_ARGS，让 cargo 正常联网解析（--locked 仍保留）。
# ---------------------------------------------------------
RUSTMK="include/rust-package.mk"

if [ -f "$RUSTMK" ]; then
  sed -i 's/^CARGO_PKG_ARGS.*$/CARGO_PKG_ARGS = /' "$RUSTMK"
  echo "✅ rust-package.mk: 已移除 cargo --offline"
  grep -n '^CARGO_PKG_ARGS' "$RUSTMK" || true
else
  echo "::warning::未找到 $RUSTMK，rust 包仍将离线编译"
fi

# ---------------------------------------------------------
# 4. shadowsocks-rust 动态链接 libstd，补 +libstd-rust 依赖
#    passwall 源的 Makefile 只写了 RUST_ARCH_DEPENDS，缺 provider，
#    并行编译时会报：
#    Package shadowsocks-rust-sslocal is missing dependencies for the
#    following libraries: libstd-<hash>.so
# ---------------------------------------------------------
SSMKS=$(find package feeds -path "*shadowsocks-rust/Makefile" 2>/dev/null || true)

if [ -z "$SSMKS" ]; then
  echo "::warning::没找到 shadowsocks-rust/Makefile，跳过 libstd-rust 依赖补丁"
else
  for SSMK in $SSMKS; do
    if grep -q 'DEPENDS:=.*libstd-rust' "$SSMK"; then
      echo "✅ 已含 +libstd-rust: $SSMK"
    else
      sed -i '0,/DEPENDS:=/s|DEPENDS:=\(.*\)|DEPENDS:=\1 +libstd-rust|' "$SSMK"
      echo "✅ 追加 +libstd-rust: $SSMK"
    fi
    grep -n 'DEPENDS:=' "$SSMK" | head -n 3 || true
  done
fi
# ---------------------------------------------------------
# 5. 放行 dnsmasq-full（PassWall2 场景必需）
#    .github/required-packages.txt 里有 !dnsmasq-full 的防撞车守卫，
#    但 PassWall2 的 defconfig 一定会启用 dnsmasq-full，
#    于是「校验关键包」步骤会因 ! 前缀判定失败而中止构建。
#    这里在编译期把它注释掉（幂等）：
#      → 本 fork 不必改动 required-packages.txt，
#        与上游保持零差异，上游改这个文件时自动合并不会冲突。
# ---------------------------------------------------------
REQ="${GITHUB_WORKSPACE:?GITHUB_WORKSPACE 未设置}/.github/required-packages.txt"

if [ -f "$REQ" ]; then
  if grep -qE '^!dnsmasq-full$' "$REQ"; then
    sed -i 's/^!dnsmasq-full$/# !dnsmasq-full/' "$REQ"
    echo "✅ required-packages.txt: 已注释 !dnsmasq-full（放行 dnsmasq-full）"
  else
    echo "✅ required-packages.txt: !dnsmasq-full 已是注释/缺失状态，无需改动"
  fi
else
  echo "::warning::未找到 $REQ，跳过 dnsmasq-full 守卫处理"
fi
