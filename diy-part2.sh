#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part2.sh
# Description: RTL9617C OpenWrt DIY script part 2（在 .config 加载之后运行，cwd = openwrt 根目录）
#
#   1) 时区 Asia/Shanghai (CST-8)
#   2) 默认 LAN 地址 192.168.10.1（2026-12-13 按用户要求，上游是 192.168.1.1）
#   3) 校验 files/www/iptv.m3u8 是否被带入（只校验，不生成）
#
# 其余保持 ponwrt 上游默认：
#   - 不改主机名（上游 OpenWrt）
#   - 不改主题（ponwrt 用 ImmortalWrt 的 luci feeds，默认已是 argon）
#   - 不加固件版本后缀（保持上游 DISTRIB_DESCRIPTION 原样）

set -euo pipefail

echo "=========================================="
echo "默认值定制：时区 (diy-part2.sh)"
echo "=========================================="

# ---------------------------------------------------------
# 1. 修改 config_generate 的默认值（首次开机生成的 /etc/config/system、network）
#   · 时区 -> CST-8 / Asia/Shanghai
#   · 默认 LAN 地址 -> 192.168.10.1（2026-12-13 按用户要求，原为 192.168.1.1）
#
#   注意：只影响「首次生成」的 /etc/config/network。sysupgrade 保留配置升级时
#   不会改已存在的 network，所以要生效必须 `sysupgrade -n`（不保留配置）。
#   DHCP 池 / 网关 / DNS 由 config_generate 按 ipad 推导，无需另改。
# ---------------------------------------------------------
CFG="package/base-files/files/bin/config_generate"

if [ -f "$CFG" ]; then
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai"

  if grep -q 'lan) ipad=${ipaddr:-"192.168.1.1"}' "$CFG"; then
    sed -i 's|lan) ipad=${ipaddr:-"192.168.1.1"}|lan) ipad=${ipaddr:-"192.168.10.1"}|' "$CFG"
  fi
  if grep -q 'lan) ipad=${ipaddr:-"192.168.10.1"}' "$CFG"; then
    echo "✅ config_generate 默认 LAN -> 192.168.10.1"
  else
    echo "::error::默认 LAN 地址改写失败（config_generate 的 lan 行变了？）"
    grep -n 'lan) ipad=' "$CFG" || true
    exit 1
  fi
else
  echo "::warning::未找到 $CFG，跳过默认值修改"
fi

# ---------------------------------------------------------
# 2. 校验 IPTV 列表已随 files/ 带入
#    workflow 在上一步已执行 `mv files openwrt/files`，OpenWrt 构建系统会把
#    files/ 的内容原样覆盖进 rootfs。这里只做存在性与内容校验，出问题早报错。
#    → 最终固件里的路径：/www/iptv.m3u8
#    → 访问地址：http://192.168.10.1/iptv.m3u8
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
