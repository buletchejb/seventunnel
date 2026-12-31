# UDPGW module (sourced, not run directly)
# badvpn-udpgw carries UDP (games, calls) for SSH / ZIVPN clients. It listens on localhost only,
# so no firewall port is opened. Built from source (BSD licence).
install_udpgw() {
  local port bin=/usr/local/bin/badvpn-udpgw ver=1.999.130
  port="$(ask 'UDPGW port (localhost only)' "${UDPGW_PORT:-$(cat "$APP_DIR/udpgw_port" 2>/dev/null || echo 7300)}")"
  valid_port "$port" || { err "Invalid port."; return 1; }
  port_free "$port" tcp badvpn-udpgw
  if [[ ! -x "$bin" ]]; then
    apt_install curl cmake make gcc libc6-dev
    msg "Building badvpn-udpgw $ver from source..."
    (
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT
      curl -fsSL --proto '=https' --tlsv1.2 -o "$tmp/src.tar.gz" "https://github.com/ambrop72/badvpn/archive/refs/tags/$ver.tar.gz"
      tar -xzf "$tmp/src.tar.gz" -C "$tmp"
      cmake -S "$tmp/badvpn-$ver" -B "$tmp/build" -DBUILD_NOTHING_BY_DEFAULT=1 -DBUILD_UDPGW=1 -DCMAKE_POLICY_VERSION_MINIMUM=3.5
      cmake --build "$tmp/build"
      install -m 755 "$tmp/build/udpgw/badvpn-udpgw" "$bin"
    )
  fi
  cat > /etc/systemd/system/uvpn-udpgw.service <<UNIT
[Unit]
Description=BadVPN UDP gateway
After=network.target

[Service]
ExecStart=$bin --loglevel warning --listen-addr 127.0.0.1:$port --max-clients 500 --max-connections-for-client 20
DynamicUser=yes
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT
  echo "$port" > "$APP_DIR/udpgw_port"
  systemctl daemon-reload
  systemctl enable uvpn-udpgw
  systemctl restart uvpn-udpgw
  ok "UDPGW ready on 127.0.0.1:$port."
}
