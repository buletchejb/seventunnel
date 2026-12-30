# SlowDNS (dnstt) module (sourced, not run directly)
install_dnstt() {
  local domain dir="$APP_DIR/dnstt" wan
  domain="$(ask 'Delegated tunnel domain (e.g. t.example.com); blank = skip' "${DNSTT_DOMAIN:-$(cat "$APP_DIR/dnstt/domain" 2>/dev/null || true)}")"
  [[ -n "$domain" ]] || { warn "No tunnel domain; SlowDNS skipped."; return 0; }
  [[ "$domain" =~ ^[A-Za-z0-9.-]+$ ]] || { err "Invalid domain."; return 1; }
  systemctl disable --now iodined 2>/dev/null || true
  if [[ ! -x /usr/local/bin/dnstt-server ]]; then
    apt_install golang-go
    msg "Building dnstt-server from source..."
    HOME=/root GOBIN=/usr/local/bin go install www.bamsoftware.com/git/dnstt.git/dnstt-server@latest
  fi
  install -d -m 700 "$dir"
  [[ -f "$dir/server.key" ]] || /usr/local/bin/dnstt-server -gen-key -privkey-file "$dir/server.key" -pubkey-file "$dir/server.pub"
  echo "$domain" > "$dir/domain"
  wan="$(wan_if)"
  [[ -n "$wan" ]] || { err "No default network interface found."; return 1; }
  # dnstt runs unprivileged on 5300; incoming UDP 53 is redirected to it.
  cat > /etc/systemd/system/uvpn-dnstt.service <<EOF
[Unit]
Description=SlowDNS (dnstt) to SSH
After=network-online.target
Wants=network-online.target

[Service]
DynamicUser=yes
LoadCredential=key:$dir/server.key
ExecStartPre=+/bin/sh -c 'iptables -C INPUT -p udp --dport 5300 -j ACCEPT 2>/dev/null || iptables -I INPUT -p udp --dport 5300 -j ACCEPT'
ExecStartPre=+/bin/sh -c 'iptables -t nat -C PREROUTING -i $wan -p udp --dport 53 -j REDIRECT --to-ports 5300 2>/dev/null || iptables -t nat -I PREROUTING -i $wan -p udp --dport 53 -j REDIRECT --to-ports 5300'
ExecStart=/bin/sh -c 'exec /usr/local/bin/dnstt-server -udp :5300 -privkey-file "\$\$CREDENTIALS_DIRECTORY/key" $domain 127.0.0.1:$(ssh_port)'
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable uvpn-dnstt
  systemctl restart uvpn-dnstt
  allow_port 53 udp
  allow_port 5300 udp
  ok "SlowDNS ready. Public key: $(cat "$dir/server.pub")"
}
