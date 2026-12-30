# OpenVPN over SSL / SSH (sourced, not run directly)
# A second, TCP-only OpenVPN that listens on localhost; reachable only through Stunnel or SSH.
tunnel_profile() {
  local src="$CLIENT_DIR/$1.ovpn"
  [[ -f "$src" && -f "$OVPN_DIR/tunnel.conf" ]] || return 0
  (umask 077; sed -e 's/^proto .*/proto tcp/' -e "s/^remote .*/remote 127.0.0.1 1195\nroute $SERVER_IP 255.255.255.255 net_gateway/" \
    "$src" > "$CLIENT_DIR/$1-tunnel.ovpn")
  [[ -f "$APP_DIR/ovpn_ws_port" ]] || return 0
  (umask 077; sed -e 's/^proto .*/proto tcp/' -e "s/^remote .*/remote $SERVER_IP $(cat "$APP_DIR/ovpn_ws_port")/" \
    "$src" > "$CLIENT_DIR/$1-ws.ovpn")
}

install_ovpntunnel() {
  local port conf=/etc/stunnel/stunnel.conf f
  [[ -f "$OVPN_DIR/server.conf" ]] || { err "OpenVPN is not installed."; return 1; }
  sed -e 's/^port .*/port 1195/' -e 's/^proto .*/proto tcp\nlocal 127.0.0.1/' \
      -e 's/^server .*/server 10.9.0.0 255.255.255.0/' -e '/^explicit-exit-notify/d' \
      "$OVPN_DIR/server.conf" > "$OVPN_DIR/tunnel.conf"
  enable_nat 10.9.0.0/24
  systemctl enable openvpn-server@tunnel
  systemctl restart openvpn-server@tunnel

  port="$(ask 'OpenVPN over SSL port' "${OVPN_SSL_PORT:-992}")"
  valid_port "$port" || { err "Invalid port."; return 1; }
  if [[ -f "$conf" ]]; then
    sed -i '/^\[ovpn\]$/,$d' "$conf"
    port_free "$port" tcp stunnel
    printf '[ovpn]\naccept = %s\nconnect = 127.0.0.1:1195\ncert = /etc/stunnel/stunnel.pem\n' "$port" >> "$conf"
    systemctl restart stunnel4
    allow_port "$port" tcp
    ok "OpenVPN over SSL on port $port."
  else
    warn "Stunnel not installed: only OpenVPN over SSH is available."
  fi
  for f in "$RSA_DIR"/pki/issued/*.crt; do
    f="${f##*/}"; tunnel_profile "${f%.crt}"
  done
  ok "OpenVPN over SSH: forward local port 1195 to 127.0.0.1:1195."
}
