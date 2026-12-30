# OpenVPN over WebSocket, plain and SSL (sourced, not run directly)
# Reuses ws-proxy.py, pointed at the localhost TCP OpenVPN on 1195.
install_ovpnws() {
  local port tls conf=/etc/stunnel/stunnel.conf f
  [[ -f "$OVPN_DIR/tunnel.conf" && -f /usr/local/lib/uvpn-ws/ws-proxy.py ]] || { err "Install the OpenVPN tunnel and SSH WebSocket first."; return 1; }
  port="$(ask 'OpenVPN WebSocket port' "${OVPN_WS_PORT:-2082}")"
  tls="$(ask 'OpenVPN SSL WebSocket port' "${OVPN_WSS_PORT:-2083}")"
  valid_port "$port" && valid_port "$tls" || { err "Invalid port."; return 1; }
  port_free "$port" tcp python3
  cat > /etc/systemd/system/uvpn-ws-ovpn.service <<EOF
[Unit]
Description=OpenVPN over WebSocket
After=network-online.target openvpn-server@tunnel.service
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 /usr/local/lib/uvpn-ws/ws-proxy.py $port 1195
DynamicUser=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable uvpn-ws-ovpn
  systemctl restart uvpn-ws-ovpn
  allow_port "$port" tcp
  if [[ -f "$conf" ]]; then
    sed -i '/^\[ovpn-ws\]$/,$d' "$conf"
    port_free "$tls" tcp stunnel
    printf '[ovpn-ws]\naccept = %s\nconnect = 127.0.0.1:%s\ncert = /etc/stunnel/stunnel.pem\n' "$tls" "$port" >> "$conf"
    systemctl restart stunnel4
    allow_port "$tls" tcp
    ok "OpenVPN SSL WebSocket on port $tls."
  fi
  (umask 077; echo "$port" > "$APP_DIR/ovpn_ws_port")
  for f in "$RSA_DIR"/pki/issued/*.crt; do
    f="${f##*/}"; tunnel_profile "${f%.crt}"
  done
  ok "OpenVPN WebSocket on port $port."
}
