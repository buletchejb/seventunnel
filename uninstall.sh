#!/usr/bin/env bash
# SevenTunnel uninstaller: removes everything setup.sh installed, including all VPN accounts and keys.
# It keeps the OS, your SSH server and root login. Usage: ./uninstall.sh   (or ./uninstall.sh -y)
set -u
[[ "$(id -u)" == 0 ]] || { echo "Run as root: sudo ./uninstall.sh" >&2; exit 1; }
if [[ "${1:-}" != -y ]]; then
  echo "This DELETES all VPN services, accounts, keys, certificates and client files on this VPS."
  read -r -p "Type YES to continue: " a
  [[ "$a" == YES ]] || { echo "Cancelled."; exit 1; }
fi

echo "== Stopping services"
units=(uvpn-limits.timer uvpn-limits.service uvpn-ws uvpn-ws-ovpn uvpn-dnstt uvpn-zivpn uvpn-zivpn-nat uvpn-udpgw
  openvpn-server@server openvpn-server@tunnel openvpn-server@tcp wg-quick@wg0 xray hysteria-server stunnel4 dropbear squid)
for f in /etc/systemd/system/uvpn-nat-*.service; do [[ -e "$f" ]] && units+=("${f##*/}"); done
for u in "${units[@]}"; do systemctl disable --now "$u" >/dev/null 2>&1; done

echo "== Removing VPN users"
for u in $(getent group uvpn | cut -d: -f4 | tr ',' ' '); do
  pkill -KILL -u "$u" 2>/dev/null
  userdel "$u" && echo "removed $u"
done
groupdel uvpn 2>/dev/null
userdel hysteria 2>/dev/null

echo "== Removing packages"
export DEBIAN_FRONTEND=noninteractive
for p in openvpn easy-rsa dropbear dropbear-bin stunnel4 squid squid-common wireguard wireguard-tools golang-go; do
  dpkg -s "$p" >/dev/null 2>&1 && apt-get purge -y "$p"
done
apt-get autoremove --purge -y

echo "== Removing files"
for l in /usr/local/bin/*; do
  [[ -L "$l" && "$(readlink "$l")" == /usr/local/lib/universal-vpn/* ]] && rm -f "$l"
done
rm -rf /usr/local/lib/universal-vpn /usr/local/lib/uvpn-ws /etc/universal-vpn \
  /etc/openvpn /etc/stunnel /etc/wireguard /etc/hysteria /etc/zivpn /etc/squid /etc/default/dropbear /etc/dropbear \
  /usr/local/etc/xray /usr/local/share/xray /var/log/xray /var/lib/xray /var/lib/hysteria /var/log/squid \
  /usr/local/bin/xray /usr/local/bin/hysteria /usr/local/bin/zivpn-hysteria /usr/local/bin/dnstt-server /usr/local/bin/badvpn-udpgw /etc/seventunnel-banner.html /etc/ssh/sshd_config.d/99-seventunnel.conf \
  /usr/local/sbin/uvpn-nat /usr/local/sbin/uvpn-zivpn-nat \
  /etc/systemd/system/uvpn-* /etc/systemd/system/xray* /etc/systemd/system/hysteria-* /etc/systemd/system/stunnel4.service \
  /etc/profile.d/uvpn-menu.sh /etc/sysctl.d/99-universal-vpn.conf \
  /var/log/universal-vpn /var/log/universal-vpn-installer.log /root/vpn-clients /root/vpn-clients.zip /root/go
systemctl daemon-reload
systemctl reset-failed

echo
echo "Done. Now type: reboot   (this clears the old firewall rules), then run setup.sh again."
