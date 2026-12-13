#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part1.sh
# Description: RTL9617C OpenWrt DIY script part 1（在 feeds update 之前运行，cwd = openwrt 根目录）
#
# 本仓库（Actions-OpenWrt-RTL9617C）用途：
#   把 lyq1996/rtl9617c-openwrt（默认 refactor 分支）编成固件，内置常用插件组合：
#     - RTL9617C 全套原生 PON / PE / QoS-v2 / FXS / WFO（来自 feeds/rtl9617c）
#     - luci-app-frpc + frpc（官方 luci / packages feed）
#     - luci-app-zerotier（官方 OpenWrt luci 缺此包，从 immortalwrt/luci 稀疏拉取）+ zerotier（官方 packages feed）
#     - luci-app-homeproxy（官方 OpenWrt luci 缺此包，从 immortalwrt/homeproxy 拉取）+ sing-box（官方 packages feed）
#     - gecoosac + luci-app-gecoosac（laipeng668/luci-app-gecoosac）
#

set -o pipefail

echo "=========================================="
echo "拉取可选插件 (diy-part1.sh - RTL9617C)"
echo "=========================================="

# 修复 crysister/rtl9617c-immortalwrt 上游 image/Makefile 中的包名拼写错误：
# net/conntrack-tools 只产出 conntrack / conntrackd，没有名为 conntrack-tools 的包，
# 在 PER_DEVICE_ROOTFS=y 下会导致最后 apk 组装 rootfs 报 "conntrack-tools (no such package)"。
IMG_MK="target/linux/rtl9617c/image/Makefile"
if [ -f "$IMG_MK" ] && grep -qw 'conntrack-tools' "$IMG_MK"; then
  sed -i 's/\bconntrack-tools\b/conntrack/g' "$IMG_MK"
  echo "✅ 已修正 $IMG_MK 中的 conntrack-tools -> conntrack"
fi

PKG_DIR="package/custom"
mkdir -p "$PKG_DIR"

clone() {  # clone <url> <dir> [branch]
  local url="$1" dir="$2" br="$3"
  [ -d "$dir" ] && { echo "已存在，跳过: $dir"; return 0; }
  echo "--- git clone $url -> $dir ---"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" 2>&1 | tail -3
  else
    git clone --depth 1 "$url" "$dir" 2>&1 | tail -3
  fi
  if [ -d "$dir" ]; then
    echo "✅ 克隆成功: $dir"
    return 0
  fi
  echo "::error::克隆失败: $url"
  return 1
}

# ---------------------------------------------------------
# FTTR —— 2026-12-13 按用户要求整套移除
#
# 原来这里会拉三个仓库并以 src-link 注入 feeds：
#   fengUi/PonWRT-TYFZA1-FTTR   （tyfza1-fttr-olt，默认已关）
#   LazuliKao/openwrt-fttr      （Rust 后端 fttr + TYFZA1 FPGA 驱动）
#   crysister/luci-app-rtl9617c-fttr（LuCI 控制中心）
# 现在全部删除：不注入 feed、不装包、.config 里也是 not set。
# 想恢复的话从 git 历史里取回本段即可（commit 见 README）。
# ---------------------------------------------------------

# ---------------------------------------------------------
# IPK/APK 安装器 feed（dhxdltx/IPK-installer）
# 顶层就是标准 OpenWrt 包目录，直接 src-git 接入即可；feed 名只能用 \w，
# 用下划线不用连字符，否则 scripts/feeds 解析 feeds.conf.default 会报语法错。
# 三个包：luci-app-pkg-installer -> pkg-installer -> pkg-installer-apk。
# ---------------------------------------------------------
if ! grep -q 'src-git ipk_installer ' feeds.conf.default; then
  echo "src-git ipk_installer https://github.com/dhxdltx/IPK-installer.git" >> feeds.conf.default
  echo "✅ 已追加 IPK 安装器 feed: ipk_installer"
fi

# ---------------------------------------------------------
# Squishy Bird 游戏 feed（dhxdltx/luci-app-squishybird）
# 顶层不是标准 feed 布局（仓库根有 tools/，包在 luci-app-squishybird/ 子目录），
# 所以用 src-link。★ 必须指向仓库根，不能直接指向包目录：
#   scripts/feeds 的 scan.mk 用 sed 's#/Makefile:.*##' 剥离包名，
#   若 Makefile 直接位于 feed 根下，剥离后残留 "Makefile:..." 畸形串，
#   导致 feeds/squishybird.index 生成失败（index missing），包不会被 install。
#   Makefile 放在子目录（feeds/squishybird/luci-app-squishybird/Makefile）才能正确索引。
# feed 名只能用 \w，下划线避免 scripts/feeds 解析 feeds.conf.default 报语法错。
# ---------------------------------------------------------
ADD_SQUISHYBIRD=false   # 2026-12-12 按用户要求裁掉（省 1.2 MiB，且无代理用途）

if [ "$ADD_SQUISHYBIRD" = "true" ]; then
SQUISHY_FEED="${GITHUB_WORKSPACE:-$PWD}/squishybird-feed"
if ! clone https://github.com/dhxdltx/luci-app-squishybird.git "$SQUISHY_FEED" main; then
  echo "::error::luci-app-squishybird 源码拉取失败"
  exit 1
fi
if [ -f "$SQUISHY_FEED/luci-app-squishybird/Makefile" ]; then
  if ! grep -q 'src-link squishybird ' feeds.conf.default; then
    echo "src-link squishybird $SQUISHY_FEED" >> feeds.conf.default
    echo "✅ 已追加 Squishy Bird feed: squishybird"
  fi
else
  echo "::error::$SQUISHY_FEED/luci-app-squishybird/Makefile 不存在"
  exit 1
fi
fi

# ---------------------------------------------------------
# 插件开关
# ---------------------------------------------------------
# 2026-12-12：以下三项已按用户要求裁掉（frpc 14.9M / gecoosac 15.5M / homeproxy+sing-box 40M），
# 全部设为 false —— 注意这些分支里带 exit 1 硬失败校验，若开着但 feed 拉不到会直接
# 让整个 workflow 失败。
ADD_GECOOSAC=false      # gecoosac + luci-app-gecoosac：集客 AC 控制器（已裁）
ADD_HOMEPROXY=false     # luci-app-homeproxy + sing-box-tiny（已裁）
ADD_ZEROTIER_LUCI=false # luci-app-zerotier（已裁）

ADD_PASSWALL2=false     # luci-app-passwall2
ADD_OPENCLASH=false     # luci-app-openclash ⚠ 依赖 Ruby/Rust，编译极慢
ADD_MOSDNS=false        # luci-app-mosdns
ADD_LUCKY=false         # luci-app-lucky（DDNS + socat）

USES_IMMORTAL_LUCI=false
if [ -f feeds.conf.default ] && grep -qi 'immortalwrt/luci' feeds.conf.default; then
  USES_IMMORTAL_LUCI=true
  echo "ℹ️ 检测到上游 feeds 使用 immortalwrt/luci（自带 homeproxy / zerotier LuCI）"
fi

# ---------------------------------------------------------
# homeproxy（immortalwrt/homeproxy：UI + 守护进程，依赖 +sing-box）
# Makefile 原生使用 include $(TOPDIR)/feeds/luci/luci.mk，可直接放 package/custom
# ---------------------------------------------------------
if [ "$ADD_HOMEPROXY" = "true" ]; then
  if [ "$USES_IMMORTAL_LUCI" = "true" ]; then
    echo "⏭️ 跳过 clone homeproxy（immortalwrt/luci feed 已自带，避免重名包冲突）"
  else
    if ! clone https://github.com/immortalwrt/homeproxy "$PKG_DIR/luci-app-homeproxy" master; then
      echo "::error::luci-app-homeproxy 拉取失败，后续 defconfig 会静默剔除该包"
      exit 1
    fi
    if [ ! -f "$PKG_DIR/luci-app-homeproxy/Makefile" ]; then
      echo "::error::$PKG_DIR/luci-app-homeproxy/Makefile 不存在，包无法被索引"
      exit 1
    fi
    rm -rf "$PKG_DIR/luci-app-homeproxy/.git"
    echo "✅ 已就绪: luci-app-homeproxy"
  fi
fi

# ---------------------------------------------------------
# luci-app-zerotier（官方 OpenWrt luci 无此包，从 immortalwrt/luci 稀疏拉取）
# ⚠ 必须将 Makefile 里的 `include ../../luci.mk` 改为 `include $(TOPDIR)/feeds/luci/luci.mk`
# ---------------------------------------------------------
if [ "$ADD_ZEROTIER_LUCI" = "true" ]; then
  if [ "$USES_IMMORTAL_LUCI" = "true" ]; then
    echo "⏭️ 跳过 clone luci-app-zerotier（immortalwrt/luci feed 已自带，避免重名包冲突）"
  else
    ZT_TMP="$(mktemp -d)/immortal-luci"
    echo "--- sparse clone immortalwrt/luci applications/luci-app-zerotier ---"
    if git clone --depth 1 --filter=blob:none --sparse -b master https://github.com/immortalwrt/luci "$ZT_TMP" 2>&1 | tail -3 \
       && git -C "$ZT_TMP" sparse-checkout set applications/luci-app-zerotier \
       && [ -f "$ZT_TMP/applications/luci-app-zerotier/Makefile" ]; then
      rm -rf "$PKG_DIR/luci-app-zerotier"
      cp -r "$ZT_TMP/applications/luci-app-zerotier" "$PKG_DIR/luci-app-zerotier"
      sed -i 's|include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|' "$PKG_DIR/luci-app-zerotier/Makefile"
      if grep -q '\.\./\.\./luci\.mk' "$PKG_DIR/luci-app-zerotier/Makefile"; then
        echo "::error::luci-app-zerotier Makefile 里的 ../../luci.mk 替换失败"
        exit 1
      fi
      echo "✅ 已就绪: luci-app-zerotier（luci.mk 路径已修正）"
    else
      echo "::error::luci-app-zerotier 拉取失败"
      rm -rf "$ZT_TMP"
      exit 1
    fi
    rm -rf "$ZT_TMP"
  fi
fi

# ---------------------------------------------------------
# passwall2
# ---------------------------------------------------------
if [ "$ADD_PASSWALL2" = "true" ]; then
  clone https://github.com/Openwrt-Passwall/openwrt-passwall2 "$PKG_DIR/openwrt-passwall2" main
  clone https://github.com/xiaorouji/openwrt-passwall-packages "$PKG_DIR/openwrt-passwall-packages" main
fi

# ---------------------------------------------------------
# openclash
# ---------------------------------------------------------
if [ "$ADD_OPENCLASH" = "true" ]; then
  echo "::warning::OpenClash 会触发 Ruby/Rust 编译，耗时极长"
  clone https://github.com/vernesong/OpenClash "$PKG_DIR/OpenClash" master
  mv "$PKG_DIR/OpenClash/luci-app-openclash" "$PKG_DIR/luci-app-openclash" 2>/dev/null
  rm -rf "$PKG_DIR/OpenClash"
fi

# ---------------------------------------------------------
# mosdns
# ---------------------------------------------------------
if [ "$ADD_MOSDNS" = "true" ]; then
  MD_TMP="$(mktemp -d)/mosdns"
  if clone https://github.com/sbwml/luci-app-mosdns "$MD_TMP" v5 \
     && [ -f "$MD_TMP/luci-app-mosdns/Makefile" ]; then
    rm -rf "$PKG_DIR/luci-app-mosdns" "$PKG_DIR/geo2txt"
    cp -r "$MD_TMP/luci-app-mosdns" "$PKG_DIR/"
    if [ -f "$MD_TMP/geo2txt/Makefile" ]; then
      cp -r "$MD_TMP/geo2txt" "$PKG_DIR/"
      echo "✅ 已拷贝: geo2txt（luci-app-mosdns 依赖）"
    fi
    echo "✅ 已拷贝: luci-app-mosdns（本体用 feeds）"
  else
    echo "::error::luci-app-mosdns 拉取失败或结构变化"
  fi
  rm -rf "$MD_TMP"
fi

# --- lucky ---
if [ "$ADD_LUCKY" = "true" ]; then
  clone https://github.com/sirpdboy/luci-app-lucky "$PKG_DIR/luci-app-lucky" main
fi

# ---------------------------------------------------------
# gecoosac（集客 AC 控制器，laipeng668 的 JS 增强版）
# ---------------------------------------------------------
if [ "$ADD_GECOOSAC" = "true" ]; then
  GECO_TMP="$(mktemp -d)/gecoosac"
  if clone https://github.com/laipeng668/luci-app-gecoosac "$GECO_TMP" main \
     && [ -f "$GECO_TMP/gecoosac/Makefile" ] \
     && [ -f "$GECO_TMP/luci-app-gecoosac/Makefile" ] \
     && [ -f "$GECO_TMP/LICENSE" ]; then
    rm -rf "$PKG_DIR/gecoosac" "$PKG_DIR/luci-app-gecoosac"
    cp -r "$GECO_TMP/gecoosac" "$PKG_DIR/"
    cp -r "$GECO_TMP/luci-app-gecoosac" "$PKG_DIR/"

    cp -f "$GECO_TMP/LICENSE" "$PKG_DIR/gecoosac/LICENSE"
    sed -i 's|\.\./LICENSE|$(CURDIR)/LICENSE|' "$PKG_DIR/gecoosac/Makefile"
    if grep -q '\.\./LICENSE' "$PKG_DIR/gecoosac/Makefile"; then
      echo "::error::gecoosac Makefile 里的 ../LICENSE 没替换成功，上游结构可能变了"
      exit 1
    fi

    echo "   gecoosac 版本: $(grep -m1 '^PKG_VERSION' "$PKG_DIR/gecoosac/Makefile" 2>/dev/null)"
  else
    echo "::error::gecoosac 拉取失败或仓库结构变化（需要 gecoosac/ 与 luci-app-gecoosac/ 两个子目录）"
    exit 1
  fi
  rm -rf "$GECO_TMP"
fi

# ---------------------------------------------------------
# honk（daeuniverse 的 eBPF 透明代理，dae 的 Rust 重写）
#
# 用的是 kenzok8/openwrt-honk 的「预编译核心」feed，两个包：
#   honk/           Build/Compile 为空：下载 honk-core-<commit>-aarch64.tar.gz，
#                   校验 SHA256 后把 core 二进制 + init 脚本 + 默认 dae 配置打包
#   luci-app-honk/  Doona 面板（静态资源 + rpcd 后端 + 中文 lmo），PKGARCH:=all
#
# 为什么不用 daeuniverse 源码版：
#   源码版要 nightly rust + bpf-linker + cmake 编 BoringSSL，CI 里编 40~60 分钟，
#   而且 rustc/bpf-linker/LLVM 三者版本必须严格对齐（历史上 run 48974727052、
#   49003081826 都是栽在这条链上）。预编译版把这段整个省掉，构建几分钟完成，
#   固件里拿到的就是同一份 upstream core 二进制。
#
# 体积（实测）：core tar.gz 13 MB → squashfs 后约 8~9 MB；Doona 资源约 1.5 MB；
#   geo 数据约 3.5 MB。fit 卷 43.3 MiB，装得下（详见 configs 第 12 节注释）。
#
# 注：kenzok8 的 Makefile **没有** +vmlinux-btf 依赖，它认的是内核自带 BTF
#   （/sys/kernel/btf/vmlinux），与本 config 的 CONFIG_KERNEL_DEBUG_INFO_BTF=y
#   一致，不需要再做依赖名替换。
# ---------------------------------------------------------
ADD_HONK=true
HONK_FEED_REPO=https://github.com/kenzok8/openwrt-honk.git

if [ "$ADD_HONK" = "true" ]; then
  HONK_FEED="${GITHUB_WORKSPACE:-$PWD}/honk-feed"
  if ! clone "$HONK_FEED_REPO" "$HONK_FEED" main; then
    echo "::error::honk feed 拉取失败"
    exit 1
  fi

  for d in honk luci-app-honk; do
    if [ ! -f "$HONK_FEED/$d/Makefile" ]; then
      echo "::error::$HONK_FEED/$d/Makefile 不存在，feed 结构可能变了"
      exit 1
    fi
  done

  # Doona 面板的静态资源 tar.gz 由 feed 自己的 PKG_SOURCE 提供，
  # 但 Build/Prepare 里要对 po 做 po2lmo，需要 luci-base/host（已由
  # PKG_BUILD_DEPENDS 声明，make 会自动编 host 端 luci-base）。

  if ! grep -q 'src-link honk_feed ' feeds.conf.default; then
    echo "src-link honk_feed $HONK_FEED" >> feeds.conf.default
    echo "✅ 已追加 honk feed: honk_feed ($HONK_FEED)"
  fi

  echo "   honk   版本: $(grep -m1 '^PKG_VERSION' "$HONK_FEED/honk/Makefile" | cut -d= -f2-)"
  echo "   doona  版本: $(grep -m1 '^PKG_VERSION' "$HONK_FEED/luci-app-honk/Makefile" | cut -d= -f2-)"
  echo "   核心归档: $(grep -m1 '^HONK_ASSET_AARCH64' "$HONK_FEED/honk/Makefile" | cut -d= -f2-)"

  # ---- 固件内固化修补（2026-12-13，设备实测两个故障）----
  # 1) 默认 UCI 是 honk.main.enabled='0'。init.d 的 boot() / start_service()
  #    在 enabled=0 时直接 return，procd 显示 "active with no instances"，
  #    LuCI 上就是「服务没起来」，其实从未尝试启动，日志一条都没有。
  # 2) control.sh 的 module_available() 只认 modules.builtin 里带路径的
  #    "/kernel/net/sched/sch_ingress.ko"；本内核把 SCH_INGRESS 编进内核（=y），
  #    modules.builtin 写的是裸文件名 "sch_ingress.ko"，匹配不上 → 内置模块被
  #    误判缺失，preflight 报「缺少内核模块 sch_ingress」直接失败。
  # 本段在 feeds install 之前改 src-link 指向的源码，改动原样进固件；
  # 不改 Makefile、不新增包文件，避免与上游结构脱节。
  python3 - "$HONK_FEED" <<'PYEOF'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
fail = False

# (1) 出厂即启用
cfg = root / "honk/files/honk.config"
text = cfg.read_text(encoding="utf-8")
new, n = re.subn(r"(option\s+enabled\s+)'0'", r"\1'1'", text, count=1)
if n != 1:
    print("::error::honk.config 里找不到 option enabled '0'")
    fail = True
else:
    cfg.write_text(new, encoding="utf-8")

# (2) modules.builtin 裸文件名也算「可用」
cs = root / "honk/files/control.sh"
text = cs.read_text(encoding="utf-8")
old = r'''[ -r "$module_dir/modules.builtin" ] && grep -Eq "/${1}\.ko$|/${module_path}\.ko$" "$module_dir/modules.builtin" && return 0'''
new = r'''[ -r "$module_dir/modules.builtin" ] && grep -Eq "(^|/)(${1}|${module_path})\.ko(\.(gz|xz|zst))?$" "$module_dir/modules.builtin" && return 0'''
if old not in text:
    print("::error::control.sh 里找不到 modules.builtin 判据，上游可能已改，需人工确认")
    fail = True
else:
    cs.write_text(text.replace(old, new), encoding="utf-8")

# (3) uci-defaults 兜底：重刷固件、honk 包被单独升级后都能自愈
boot = root / "honk/files/90-honk-boot"
text = boot.read_text(encoding="utf-8")
if "honk-firmware-defaults v1" not in text:
    anchor = "/etc/init.d/honk enable\n"
    block = '''/etc/init.d/honk enable

# ---- honk-firmware-defaults v1 ----
# 出厂即启用：重刷固件时本脚本随新 rootfs 重新出现并执行一次，把保留下来的
# 旧配置（enabled=0，或旧版段名 honk.config）纠正回来。包升级不动
# /etc/config/honk，所以平时重启不会反复覆盖用户在面板里的开关。
if ! uci -q get honk.main >/dev/null 2>&1; then
	uci -q set honk.main=honk
fi
uci -q set honk.main.enabled='1'
uci -q set honk.main.boot_enabled='1'
uci -q commit honk

# 内置模块判定自愈：本内核把 sch_ingress 编进内核，modules.builtin 写的是裸
# 文件名，旧 control.sh 只认带路径的写法 → 误判缺失。固件里的副本已修好，
# 这里只兜底 honk 包被单独升级覆盖的情况。
if [ -f /usr/share/honk/control.sh ] && ! grep -qF '(^|/)' /usr/share/honk/control.sh 2>/dev/null; then
\tsed -i '/^module_available() {$/a\\    [ -r "/lib/modules/$(uname -r)/modules.builtin" ] && grep -qxF "$1.ko" "/lib/modules/$(uname -r)/modules.builtin" && return 0' /usr/share/honk/control.sh
fi
'''
    text = text.replace(anchor, block, 1)
    boot.write_text(text, encoding="utf-8")

if fail:
    sys.exit(1)
print("✅ honk 固件内固化修补完成：默认启用 + 内置模块判定 + uci-defaults 兜底")
PYEOF
fi

# ---------------------------------------------------------
# 校验：默认开启的插件必须拉到，否则 defconfig 会静默剔除
# ---------------------------------------------------------
if [ "$ADD_GECOOSAC" = "true" ]; then
  for d in gecoosac luci-app-gecoosac; do
    if [ ! -f "$PKG_DIR/$d/Makefile" ]; then
      echo "::error::$d 未拉到，config 里的 =y 会被 defconfig 剔除"
      exit 1
    fi
  done
fi

if [ "$USES_IMMORTAL_LUCI" != "true" ]; then
  if [ "$ADD_HOMEPROXY" = "true" ] && [ ! -f "$PKG_DIR/luci-app-homeproxy/Makefile" ]; then
    echo "::error::luci-app-homeproxy 未拉到"
    exit 1
  fi
  if [ "$ADD_ZEROTIER_LUCI" = "true" ] && [ ! -f "$PKG_DIR/luci-app-zerotier/Makefile" ]; then
    echo "::error::luci-app-zerotier 未拉到"
    exit 1
  fi
fi

echo "=========================================="
echo "diy-part1.sh 完成"
echo "=========================================="
