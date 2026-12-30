# SSH WebSocket module (sourced, not run directly)
install_websocket() {
  local port conf=/etc/stunnel/stunnel.conf
  port="$(ask 'SSH WebSocket port' "${WS_PORT:-80}")"
  valid_port "$port" || { err "Invalid port."; return 1; }
  port_free "$port" tcp python3
  apt_install python3
  install -D -m 644 "$BASE_DIR/modules/ws-proxy.py" /usr/local/lib/uvpn-ws/ws-proxy.py
  cat > /etc/systemd/system/uvpn-ws.service <<EOF
[Unit]
Description=SSH over WebSocket
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 /usr/local/lib/uvpn-ws/ws-proxy.py $port $(ssh_port)
DynamicUser=yes
AmbientCapabilities=CAP_NET_BIND_SERVICE
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable uvpn-ws
  systemctl restart uvpn-ws
  allow_port "$port" tcp
  # The TLS port then serves both SSH-over-SSL and SSL WebSocket.
  if [[ -f "$conf" ]]; then
    sed -i "s/^connect = .*/connect = 127.0.0.1:$port/" "$conf"
    systemctl restart stunnel4
    ok "SSL WebSocket enabled on the Stunnel port."
  else
    warn "Stunnel not installed: only non-SSL WebSocket is available."
  fi
  ok "SSH WebSocket listening on port $port."
}
