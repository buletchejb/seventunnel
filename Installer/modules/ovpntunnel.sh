# OpenVPN over SSL / SSH (sourced, not run directly)
# A second, TCP-only OpenVPN that listens on localhost; reachable only through Stunnel or SSH.
tunnel_profile() {
  local src="$CLIENT_DIR/$1.ovpn"
  [[ -f "$src" && -f "$OVPN_DIR/tunnel.conf" ]] || return 0
  (umask 077; sed -e 's/^proto .*/proto tcp/' -e "s/^remote .*/remote 127.0.0.1 1195\nroute $SERVER_IP 255.255.255.255 net_gateway/" \
    "$src" > "$CLIENT_DIR/$1-tunnel.ovpn")
  if [[ -f "$APP_DIR/ovpn_tcp_port" ]]; then
    (umask 077; sed -e 's/^proto .*/proto tcp/' -e "s/^remote .*/remote $SERVER_IP $(cat "$APP_DIR/ovpn_tcp_port")/" \
      "$src" > "$CLIENT_DIR/$1-tcp.ovpn")
  fi
  [[ -f "$APP_DIR/ovpn_ws_port" ]] || return 0
  (umask 077; sed -e 's/^proto .*/proto tcp/' -e "s/^remote .*/remote $SERVER_IP $(cat "$APP_DIR/ovpn_ws_port")/" \
    "$src" > "$CLIENT_DIR/$1-ws.ovpn")
}

# A public OpenVPN TCP server (the main one is UDP). Its own subnet, same certificates.
install_ovpntcp() {
  local tport
  [[ "$(awk '$1=="proto"{print $2}' "$OVPN_DIR/server.conf")" == udp ]] || return 0
  tport="$(ask 'OpenVPN TCP port' "${OVPN_TCP_PORT:-1194}")"
  valid_port "$tport" || { err "Invalid port."; return 1; }
  port_free "$tport" tcp openvpn
  sed -e "s/^port .*/port $tport/" -e 's/^proto .*/proto tcp/' \
      -e 's/^server .*/server 10.7.0.0 255.255.255.0/' -e '/^explicit-exit-notify/d' \
      "$OVPN_DIR/server.conf" > "$OVPN_DIR/tcp.conf"
  enable_nat 10.7.0.0/24
  systemctl enable openvpn-server@tcp
  systemctl restart openvpn-server@tcp
  sleep 2
  systemctl is-active --quiet openvpn-server@tcp || { err "openvpn-server@tcp did not start."; return 1; }
  echo "$tport" > "$APP_DIR/ovpn_tcp_port"
  allow_port "$tport" tcp
  ok "OpenVPN TCP on port $tport."
}

install_ovpntunnel() {
  local port conf=/etc/stunnel/stunnel.conf f
  [[ -f "$OVPN_DIR/server.conf" ]] || { err "OpenVPN is not installed."; return 1; }
  sed -e 's/^port .*/port 1195/' -e 's/^proto .*/proto tcp\nlocal 127.0.0.1/' \
      -e 's/^server .*/server 10.6.0.0 255.255.255.0/' -e '/^explicit-exit-notify/d' \
      "$OVPN_DIR/server.conf" > "$OVPN_DIR/tunnel.conf"
  enable_nat 10.6.0.0/24
  systemctl enable openvpn-server@tunnel
  systemctl restart openvpn-server@tunnel

  install_ovpntcp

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
