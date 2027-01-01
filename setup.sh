#!/usr/bin/env bash
# SevenTunnel VPS installer: downloads the files below, then runs Installer/install.sh
set -euo pipefail

# >>> your public repository (already set) <<<
BASE="${BASE:-https://raw.githubusercontent.com/buletchejb/seventunnel/main}"

FILES=(
  Installer/commands/add-all
  Installer/commands/add-hy2
  Installer/commands/add-ovpn
  Installer/commands/add-ss
  Installer/commands/add-ssh
  Installer/commands/add-sshws
  Installer/commands/add-trial
  Installer/commands/add-trojan
  Installer/commands/add-wg
  Installer/commands/add-ws
  Installer/commands/add-xray
  Installer/commands/add-zivpn
  Installer/commands/del-all
  Installer/commands/del-hy2
  Installer/commands/del-ovpn
  Installer/commands/del-ss
  Installer/commands/del-ssh
  Installer/commands/del-trojan
  Installer/commands/del-wg
  Installer/commands/del-xray
  Installer/commands/del-zivpn
  Installer/commands/list-accounts
  Installer/commands/list-ssh
  Installer/commands/menu
  Installer/commands/renew-account
  Installer/commands/vpn-expire
  Installer/commands/vpn-files
  Installer/commands/vpn-sshws
  Installer/commands/vpn-status
  Installer/install.sh
  Installer/lib/cert.vars
  Installer/lib/common.sh
  Installer/modules/all.sh
  Installer/modules/banner.sh
  Installer/modules/dnstt.sh
  Installer/modules/dropbear.sh
  Installer/modules/export.sh
  Installer/modules/hysteria2.sh
  Installer/modules/limits.sh
  Installer/modules/openvpn.sh
  Installer/modules/ovpnsshws.sh
  Installer/modules/ovpntunnel.sh
  Installer/modules/ovpnws.sh
  Installer/modules/ports.sh
  Installer/modules/shadowsocks.sh
  Installer/modules/squid.sh
  Installer/modules/ssh.sh
  Installer/modules/stunnel.sh
  Installer/modules/trial.sh
  Installer/modules/trojan.sh
  Installer/modules/udpgw.sh
  Installer/modules/websocket.sh
  Installer/modules/wireguard.sh
  Installer/modules/ws-proxy.py
  Installer/modules/xray.sh
  Installer/modules/xrayws.sh
  Installer/modules/zivpn.sh
)

[[ "$(id -u)" == 0 ]] || { echo "Run as root: sudo ./setup.sh" >&2; exit 1; }
[[ "$BASE" != *USERNAME* ]] || { echo "Set BASE in setup.sh first." >&2; exit 1; }
# a minimal VPS may have neither wget nor curl
if command -v wget >/dev/null 2>&1; then dl() { wget -q -O "$2" "$1"; }
elif command -v curl >/dev/null 2>&1; then dl() { curl -fsSL -o "$2" "$1"; }
else
  apt-get update -qq && apt-get install -y -qq wget >/dev/null
  dl() { wget -q -O "$2" "$1"; }
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
for f in "${FILES[@]}"; do
  echo "Downloading $f"
  mkdir -p "$tmp/$(dirname "$f")"
  dl "$BASE/$f" "$tmp/$f" || { echo "Download failed: $BASE/$f (is the repository public, and is the file uploaded?)" >&2; exit 1; }
done
bash "$tmp/Installer/install.sh" "$@"
