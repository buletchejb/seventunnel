# squid module (sourced, not run directly)
install_squid() {
  local port allowed tmp
  port="$(ask 'Squid proxy port' '8080')"
  valid_port "$port" || { err "Invalid port."; return 1; }
  allowed="$(ask 'Allowed client IP/CIDR (e.g. 203.0.113.5/32); blank = local only' "${SQUID_ALLOW:-}")"
  if [[ -n "$allowed" ]]; then
    [[ "$allowed" =~ ^[0-9a-fA-F:.]+(/[0-9]{1,3})?$ && ! "$allowed" =~ /0+$ ]] || { err "Invalid or unsafe IP/CIDR."; return 1; }
  fi
  port_free "$port" tcp squid
  apt_install squid
  tmp="$(mktemp)"
  {
    echo "# Managed by Universal VPN VPS Installer"
    echo "http_port $port"
    echo "visible_hostname $(hostname)"
    echo "acl allowed_clients src 127.0.0.1/32 ::1"
    if [[ -n "$allowed" ]]; then echo "acl allowed_clients src $allowed"; fi
    echo "http_access allow allowed_clients"
    echo "http_access deny all"
    echo "cache deny all"
    echo "access_log stdio:/var/log/squid/access.log"
  } > "$tmp"
  squid -k parse -f "$tmp" || { rm -f "$tmp"; err "Invalid Squid config; nothing changed."; return 1; }
  [[ -f /etc/squid/squid.conf ]] && cp -a /etc/squid/squid.conf "/etc/squid/squid.conf.bak.$(date +%s)"
  install -m 644 "$tmp" /etc/squid/squid.conf
  rm -f "$tmp"
  systemctl enable squid
  systemctl restart squid
  [[ -n "$allowed" ]] && allow_port "$port" tcp
  ok "Squid ready at $SERVER_IP:$port (IP allowlist only)."
}
