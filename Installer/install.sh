#!/usr/bin/env bash
# Installs every protocol in one run.  Usage: bash install.sh
# Optional: DNSTT_DOMAIN=t.example.com  SQUID_ALLOW=203.0.113.5/32  SERVER_IP=...
set -Eeuo pipefail
IFS=$'\n\t'
SRC="$(dirname "$(readlink -f "$0")")"
DEST=/usr/local/lib/universal-vpn
. "$SRC/lib/common.sh"
for f in "$SRC"/modules/*.sh; do . "$f"; done
AUTO=1

need_root
detect_os
trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR
setup_base
[[ -n "$SERVER_IP" ]] || SERVER_IP="$(public_ip)"
[[ "$SERVER_IP" =~ ^[0-9.]+$ ]] || { err "No public IP. Rerun with SERVER_IP=x.x.x.x"; exit 1; }
echo "$SERVER_IP" > "$APP_DIR/server_ip"

# Install the management commands first, so they exist even if a module fails.
if [[ "$SRC" != "$DEST" ]]; then
  mkdir -p "$DEST"
  cp -r "$SRC/lib" "$SRC/modules" "$SRC/commands" "$SRC/install.sh" "$DEST/"
fi
for f in "$DEST"/commands/*; do
  chmod 755 "$f"
  ln -sfn "$f" "/usr/local/bin/${f##*/}"
done

LOG_DIR=/var/log/universal-vpn
install -d -m 700 "$LOG_DIR"
declare -A SERVICE=([ssh]=ssh [websocket]=uvpn-ws [ovpntunnel]=openvpn-server@tunnel [ovpnws]=uvpn-ws-ovpn [dropbear]=dropbear [openvpn]=openvpn-server@server [stunnel]=stunnel4
  [xray]=xray [xrayws]=xray [hysteria2]=hysteria-server [zivpn]=uvpn-zivpn [trojan]=xray [shadowsocks]=xray [wireguard]=wg-quick@wg0 [dnstt]=uvpn-dnstt [squid]=squid [udpgw]=uvpn-udpgw)

cat > /etc/profile.d/uvpn-menu.sh <<'EOF'
case $- in *i*) if [ "$(id -u)" = 0 ] && [ -t 0 ] && [ -x /usr/local/bin/menu ]; then /usr/local/bin/menu; fi;; esac
EOF

failed=""
for m in ssh dropbear openvpn stunnel websocket ovpntunnel ovpnws xray xrayws trojan shadowsocks wireguard hysteria2 zivpn dnstt squid udpgw; do
  fn="install_$m"
  mlog="$LOG_DIR/$m.log"
  : > "$mlog"; chmod 600 "$mlog"
  msg "===== $m ====="
  # Not called inside "if" or "||": that would switch off error checking in the module.
  set +e
  trap - ERR
  run "$fn" 2>&1 | tee -a "$mlog"
  rc=${PIPESTATUS[0]}
  trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR
  set -e
  # A module can finish without errors while its service still fails to start.
  if (( rc == 0 )) && ! { [[ "$m" == dnstt && ! -f "$APP_DIR/dnstt/domain" ]]; }; then
    sleep 2
    if ! systemctl is-active --quiet "${SERVICE[$m]}"; then
      err "Service ${SERVICE[$m]} is not running." 2>&1 | tee -a "$mlog"
      rc=1
    fi
  fi
  if (( rc != 0 )); then
    { echo "--- service log ---"; journalctl -u "${SERVICE[$m]}" -n 30 --no-pager; } >>"$mlog" 2>&1 || true
    failed+=" $m"
  fi
done

AUTO=0
run install_timer || failed+=" timer"
run install_banner || failed+=" banner"
first_accounts
run check_ovpn_sshws || warn "OpenVPN over SSH WebSocket is not fully ready (see above). Fix it, then run: vpn-sshws"
run export_files || failed+=" export"

echo
if [[ -z "$failed" ]]; then
  ok "Install finished with no errors."
else
  err "Failed:$failed"
  for m in $(tr ' ' '\n' <<<"$failed"); do
    [[ -f "$LOG_DIR/$m.log" ]] || continue
    echo "---- $m (full log: $LOG_DIR/$m.log) ----"
    grep -E 'ERR|^E:|rror' "$LOG_DIR/$m.log" | tail -n 5 || tail -n 5 "$LOG_DIR/$m.log"
  done
fi
echo "Type: menu   |   Commands: add-all del-all add-ssh add-ovpn add-hy2 add-zivpn add-trojan add-ss add-wg add-xray add-ws del-ssh del-ovpn del-hy2 del-zivpn del-trojan del-ss del-wg del-xray list-ssh vpn-status vpn-files list-accounts renew-account add-trial add-sshws vpn-sshws"
