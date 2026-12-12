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
# FTTR feeds（设备：天邑 TYFZA1 / RTL9617C）
#
# 1) fengUi/PonWRT-TYFZA1-FTTR：只保留 tyfza1-fttr-olt（当前默认关闭，
#    留着方便切换）。它与下面两个包都会装 luci-app-fttr.json，不能同时开；
#    其余 4 个目录要么不是独立 OpenWrt 包，要么与新 feed 同名，全部清掉。
# 2) LazuliKao/openwrt-fttr @ feat/tianyi-tyfza1：Rust 后端 + TYFZA1 FPGA 驱动
# 3) crysister/luci-app-rtl9617c-fttr @ package：配套 LuCI 控制中心
# 这两个分支正是 crysister/rtl9617c-packages 里的子模块指向版本。
# ---------------------------------------------------------
FTTR_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr-feed"
if [ ! -d "$FTTR_FEED" ]; then
  if ! clone https://github.com/fengUi/PonWRT-TYFZA1-FTTR.git "$FTTR_FEED" main; then
    echo "::error::FTTR feed 源码拉取失败"
    exit 1
  fi
fi
if [ -d "$FTTR_FEED/fttr" ]; then
  rm -rf "$FTTR_FEED/fttr/luci-app-fttr-src" \
         "$FTTR_FEED/fttr/tyfza1-fttr-ni" \
         "$FTTR_FEED/fttr/luci-app-fttr" \
         "$FTTR_FEED/fttr/openwrt-fttr"
  if ! grep -q 'src-link fttr ' feeds.conf.default; then
    echo "src-link fttr $FTTR_FEED/fttr" >> feeds.conf.default
    echo "✅ 已追加 FTTR feed: $FTTR_FEED/fttr"
  fi
  echo "   FTTR 可用包: $(find "$FTTR_FEED/fttr" -mindepth 1 -maxdepth 1 -type d -printf '%f ' 2>/dev/null)"
else
  echo "::error::$FTTR_FEED/fttr 不存在，FTTR feed 未添加"
  exit 1
fi

FTTR_CORE_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr_core-feed"
# 上游 rtl9617c-packages 已把 openwrt-fttr 子模块分支从 feat/tianyi-tyfza1
# 切到 main（TYFZA1 优化已合入 main 并带安全加固），这里跟随保持一致。
if ! clone https://github.com/LazuliKao/openwrt-fttr.git "$FTTR_CORE_FEED" main; then
  echo "::error::openwrt-fttr (main) 拉取失败"
  exit 1
fi
if [ -f "$FTTR_CORE_FEED/fttr/Makefile" ] && [ -f "$FTTR_CORE_FEED/tyfza1-cane-fpga/Makefile" ]; then
  if ! grep -q 'src-link fttr_core ' feeds.conf.default; then
    echo "src-link fttr_core $FTTR_CORE_FEED" >> feeds.conf.default
    echo "✅ 已追加 FTTR core feed: $FTTR_CORE_FEED"
  fi
else
  echo "::error::openwrt-fttr 缺少 fttr/Makefile 或 tyfza1-cane-fpga/Makefile"
  exit 1
fi

FTTR_LUCI_FEED="${GITHUB_WORKSPACE:-$PWD}/fttr_luci-feed"
if ! clone https://github.com/crysister/luci-app-rtl9617c-fttr.git "$FTTR_LUCI_FEED" package; then
  echo "::error::luci-app-rtl9617c-fttr (package) 拉取失败"
  exit 1
fi
if [ -f "$FTTR_LUCI_FEED/Makefile" ]; then
  if ! grep -q 'src-link fttr_luci ' feeds.conf.default; then
    echo "src-link fttr_luci $FTTR_LUCI_FEED" >> feeds.conf.default
    echo "✅ 已追加 FTTR LuCI feed: $FTTR_LUCI_FEED"
  fi
else
  echo "::error::$FTTR_LUCI_FEED/Makefile 不存在"
  exit 1
fi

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
# 两种 feed 接法的区别：本脚本里其它 feed 都是标准布局（包目录直接在 feed 根下），
# 而 honk 的 Makefile 不做 PKG_SOURCE 下载，Build/Prepare 直接 CP 同级的 src/
# 目录，所以除了 clone feed 还要在 honk/ 里再 clone 一次上游源码，否则
# 编译时报 "the source tree is missing at .../honk/src"。
#
# ⚠ 体积：honk-core 是静态链接的 Rust + BoringSSL + 内嵌 doona UI，
#   apk 压缩后约 16MB、装完约 30MB 逻辑，xz 压进 squashfs 后约 8MB。
#   实测本机型刷机后布局（2026-12-12 从设备确认）：
#     ubi0_0 factory  124 KiB
#     ubi0_1 fit      43.3 MiB  ← kernel + squashfs rootfs，当前固件已占满
#     ubi0_2 rootfs_data 189.0 MiB ← 可写 overlay，装包空间充裕
#   所以压力在 fit 卷：已裁掉 frpc/zerotier/homeproxy(sing-box)/gecoosac/
#   filebrowser/squishybird，释放约 27MB 压缩空间，覆盖 BTF 增量。
#   honk 本体最终走 fallback —— .config 里 honk/luci-app-honk/v2ray-geo* 是
#   =m（只编 apk 不进固件），workflow 把它收进固件产物的 offline/ 目录，
#   刷机后 apk add 装到 189MB 的 rootfs_data。内核侧 veth/cls_bpf/BTF
#   仍必须 =y 进固件，那是 honk 的运行时前提。
# ---------------------------------------------------------
ADD_HONK=true
HONK_FEED_REPO=https://github.com/daeuniverse/openwrt-packages.git
HONK_SRC_REPO=https://github.com/daeuniverse/honk.git
HONK_TAG=v0.1.0-beta.7

if [ "$ADD_HONK" = "true" ]; then
  HONK_FEED="${GITHUB_WORKSPACE:-$PWD}/honk-feed"
  if [ ! -d "$HONK_FEED" ]; then
    if ! clone "$HONK_FEED_REPO" "$HONK_FEED" main; then
      echo "::error::honk feed 拉取失败"
      exit 1
    fi
  fi
  if [ ! -f "$HONK_FEED/honk/Makefile" ] || [ ! -f "$HONK_FEED/luci-app-honk/Makefile" ]; then
    echo "::error::$HONK_FEED 里没有 honk/ 或 luci-app-honk/，feed 结构可能变了"
    exit 1
  fi

  if [ ! -d "$HONK_FEED/honk/src" ]; then
    echo "--- git clone $HONK_SRC_REPO ($HONK_TAG) -> honk/src ---"
    git clone --depth 1 -b "$HONK_TAG" "$HONK_SRC_REPO" "$HONK_FEED/honk/src" 2>&1 | tail -3
  fi
  if [ ! -f "$HONK_FEED/honk/src/Cargo.toml" ]; then
    echo "::error::honk 源码没拉到（$HONK_FEED/honk/src/Cargo.toml 不存在）"
    exit 1
  fi

  # 内核侧依赖改写：
  # honk 的 DEPENDS 写死 +vmlinux-btf，那是给「内核不带 BTF 的官方 OpenWrt」
  # 用的分离 blob 包（编译时必须传 VMLINUX_BTF_SRC，指向与本机 uname -r
  # 精确匹配的 BTF 文件，我们手上没有）。
  # ImmortalWrt 这套树我们直接让内核自带 BTF（.config 里
  # CONFIG_KERNEL_DEBUG_INFO_BTF=y → 运行时 /sys/kernel/btf/vmlinux），
  # 所以把依赖换成 feed 里的空壳包 vmlinux-btf-builtin（PROVIDES @vmlinux-btf）。
  sed -i 's/+vmlinux-btf /+vmlinux-btf-builtin /' "$HONK_FEED/honk/Makefile"
  if ! grep -q '+vmlinux-btf-builtin ' "$HONK_FEED/honk/Makefile"; then
    echo "::error::honk Makefile 的 vmlinux-btf 依赖替换失败（上游 DEPENDS 变了？）"
    exit 1
  fi

  if ! grep -q 'src-link daeuniverse ' feeds.conf.default; then
    echo "src-link daeuniverse $HONK_FEED" >> feeds.conf.default
    echo "✅ 已追加 honk feed: daeuniverse ($HONK_FEED)"
  fi

  # honk 是 Rust + eBPF(nightly) 项目，构建环境必须在 make 之前就位。
  # 工具链版本一律从 honk 仓库自带的 rust-toolchain.toml 读，不写死。
  tc_of() { sed -n 's/^[[:space:]]*channel[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$1" 2>/dev/null | head -1; }
  TC_MAIN="$(tc_of "$HONK_FEED/honk/src/rust-toolchain.toml")"
  TC_EBPF="$(tc_of "$HONK_FEED/honk/src/crates/honk-ebpf/rust-toolchain.toml")"
  echo "   honk 工具链: main=${TC_MAIN:-<默认>} ebpf=${TC_EBPF:-<未读到>}"

  # 工具链被抢占的修正（run 48974727052 实测暴露）：
  # OpenWrt 的 feeds/packages/lang/rust 会把 host rustc 1.96.1 装进
  # staging_dir/host/bin，而 make 给 recipe 的 PATH 把该目录排在前头，于是
  # rustup 装的 1.100.0 形同摆设，honk 的 aya 0.16 直接拒绝：
  #   error: rustc 1.96.1 is not supported ... aya@0.16.0 requires rustc 1.98.0
  #
  # 补丁位置很关键：不能写在 honk/Makefile 的 Build/Compile 里。OpenWrt 的
  # package.mk 会让 recipe 走两次展开，$$HOME 第一次变 $HOME、第二次把 $H
  # 当变量吃掉，实测生成 PATH="OME/.cargo/bin:ATH"，连 sh 都找不到
  # （run 48983654649: bash: sh: command not found / Error 127）。
  # 所以改在 build.sh 里设：它只经 shell 一层，$HOME 正常展开。
  #
  # RUSTUP_TOOLCHAIN 只影响主程序；build.rs 编 eBPF 用的是 `cargo +<nightly>`，
  # 命令行 +toolchain 的优先级高于该环境变量，eBPF 仍走 nightly + rust-src。
  if ! grep -q 'honk-diy-rust-path' "$HONK_FEED/honk/build.sh"; then
    python3 - "$HONK_FEED/honk/build.sh" "${TC_MAIN:-1.100.0}" <<'PATCH_HONK_RUST'
import io, sys

path, tc = sys.argv[1], sys.argv[2]
src = io.open(path, encoding='utf-8').read()

anchor = 'set -eu\n'
inject = (
    'set -eu\n'
    '\n'
    '# honk-diy-rust-path: OpenWrt 的 host rustc 在 staging_dir/host/bin，\n'
    '# 排在 PATH 前面会遮蔽 rustup 装的主工具链，这里前置之。\n'
    'HONK_HOME="${HOME:-/home/runner}"\n'
    'PATH="${HONK_HOME}/.cargo/bin:${PATH}"\n'
    'export PATH\n'
    'CARGO_HOME="${HONK_HOME}/.cargo"\n'
    'export CARGO_HOME\n'
    'RUSTUP_HOME="${HONK_HOME}/.rustup"\n'
    'export RUSTUP_HOME\n'
    'RUSTUP_TOOLCHAIN="%s"\n'
    'export RUSTUP_TOOLCHAIN\n'
    'echo "honk: rustc=$(command -v rustc) ($(rustc --version 2>&1 | head -1))"\n'
) % tc

if anchor not in src:
    sys.exit('build.sh 里找不到 "set -eu" 锚点，无法注入工具链环境')

src = src.replace(anchor, inject, 1)
io.open(path, 'w', encoding='utf-8').write(src)
PATCH_HONK_RUST
  fi
  if ! grep -q 'honk-diy-rust-path' "$HONK_FEED/honk/build.sh"; then
    echo "::error::honk build.sh 的工具链前置补丁没打上（上游 build.sh 结构变了？）"
    exit 1
  fi

  if command -v rustup >/dev/null 2>&1; then
    [ -n "$TC_MAIN" ] && rustup toolchain install "$TC_MAIN" --profile minimal 2>&1 | tail -2
    if [ -n "$TC_EBPF" ]; then
      # eBPF 对象要用 nightly 的 rust-src，llvm-tools 供 objcopy 之类使用
      rustup toolchain install "$TC_EBPF" --profile minimal \
        --component rust-src --component llvm-tools 2>&1 | tail -2
    else
      echo "::warning::没读到 honk-ebpf 的 nightly 工具链，eBPF 对象可能编不出来"
    fi
    # honk 用 `cargo build --target <arch>-unknown-linux-musl` 交叉编译，
    # 主工具链得先装好对应 target 的 std
    if [ -n "$TC_MAIN" ]; then
      rustup target add aarch64-unknown-linux-musl x86_64-unknown-linux-musl \
        --toolchain "$TC_MAIN" 2>&1 | tail -2
    fi
  else
    echo "::error::runner 上没有 rustup，honk 无法构建"
    exit 1
  fi

  # bpf-linker：eBPF 链接器。用预编译二进制，避免现场编 LLVM 后端（很慢）。
  # 版本必须与 honk 钉的 nightly 所用 LLVM 匹配，否则 bpf-linker 读 rustc
  # 产出的 bitcode 会失败（run 48991250781 实测）：
  #   = note: ERROR llvm: Invalid record
  #          Error: failure linking module .../honk_ebpf.*.rcgu.o
  # 所以版本与哈希一律从 honk 仓库的 .github/ci/pins.env 读取（与官方 CI
  # 同源），不写死 —— 之前写死 0.10.4，而 v0.1.0-beta.7 钉的是 0.11.0。
  BPF_PINS="$HONK_FEED/honk/src/.github/ci/pins.env"
  BPF_LINKER_VER=""
  BPF_LINKER_SHA=""
  if [ -f "$BPF_PINS" ]; then
    BPF_LINKER_VER="$(sed -n 's/^BPF_LINKER_VERSION=//p' "$BPF_PINS" | tr -d '\r' | head -1)"
    BPF_LINKER_SHA="$(sed -n 's/^BPF_LINKER_SHA256=//p' "$BPF_PINS" | tr -d '\r' | head -1)"
  fi
  BPF_LINKER_VER="${BPF_LINKER_VER:-0.11.0}"
  echo "   bpf-linker 目标版本: ${BPF_LINKER_VER}${BPF_LINKER_SHA:+ (有哈希)}"

  # 已装但版本不符时也要重装（缓存/镜像里可能残留旧版本）
  if ! bpf-linker --version 2>/dev/null | grep -qF "$BPF_LINKER_VER"; then
    BPF_URL="https://github.com/aya-rs/bpf-linker/releases/download/v${BPF_LINKER_VER}/bpf-linker-x86_64-unknown-linux-musl.tar.zst"
    if ! curl -fsSL --retry 3 --retry-delay 5 -o /tmp/bpf-linker.tar.zst "$BPF_URL"; then
      echo "::error::bpf-linker ${BPF_LINKER_VER} 下载失败"
      exit 1
    fi
    if [ -n "$BPF_LINKER_SHA" ]; then
      if ! echo "${BPF_LINKER_SHA}  /tmp/bpf-linker.tar.zst" | sha256sum -c - >/dev/null 2>&1; then
        echo "::error::bpf-linker 压缩包 SHA256 与 pins.env 不符"
        exit 1
      fi
    else
      echo "::warning::pins.env 里没读到 BPF_LINKER_SHA256，跳过哈希校验"
    fi
    mkdir -p "$HOME/.cargo/bin"
    if ! tar --zstd -xf /tmp/bpf-linker.tar.zst -C "$HOME/.cargo/bin"; then
      echo "::error::bpf-linker 解包失败"
      exit 1
    fi
    echo "✅ bpf-linker $(bpf-linker --version 2>&1 | head -1)"
  else
    echo "✅ bpf-linker 已就位: $(bpf-linker --version 2>&1 | head -1)"
  fi
  # 后续 make 步骤是新的 shell，必须显式把 cargo bin 目录带过去
  if [ -n "${GITHUB_PATH:-}" ]; then
    echo "$HOME/.cargo/bin" >> "$GITHUB_PATH"
  else
    export PATH="$HOME/.cargo/bin:$PATH"
  fi

  # honk 的 BoringSSL / SQLite 走 CMake 构建，需要这些宿主工具
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -qq >/dev/null 2>&1 || true
    sudo apt-get install -y -qq --no-install-recommends \
      cmake ninja-build pkg-config zstd perl 2>&1 | tail -2
  fi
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
