# Hysteria 2 module (sourced, not run directly)
# Users live in $APP_DIR/hy2_users ("name password"); config.yaml is generated from it.
hy2_write_config() {
  local port tmp
  port="$(cat "$APP_DIR/hy2_port")"
  tmp="$(mktemp)"
  {
    printf 'listen: :%s\ntls:\n  cert: %s/server.crt\n  key: %s/server.key\n' "$port" "$HY2_DIR" "$HY2_DIR"
    printf 'auth:\n  type: userpass\n  userpass:\n'
    awk '{printf "    \"%s\": \"%s\"\n", $1, $2}' "$APP_DIR/hy2_users"
  } > "$tmp"
  install -m 640 -g "$(id -gn hysteria)" "$tmp" "$HY2_DIR/config.yaml"
  rm -f "$tmp"
  systemctl restart hysteria-server
}

install_hysteria2() {
  local port installer
  port="$(ask 'Hysteria 2 UDP port' "${HY2_PORT:-$(cat "$APP_DIR/hy2_port" 2>/dev/null || echo 443)}")"
  valid_port "$port" || { err "Invalid port."; return 1; }
  port_free "$port" udp hysteria
  apt_install curl openssl
  installer="$(mktemp)"
  curl -fsSL --proto '=https' --tlsv1.2 https://get.hy2.sh/ -o "$installer"
  bash "$installer"
  rm -f "$installer"
  install -d -m 755 "$HY2_DIR"
  if [[ ! -f "$HY2_DIR/server.crt" ]]; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
      -keyout "$HY2_DIR/server.key" -out "$HY2_DIR/server.crt" -subj "/CN=vpn.local" -addext "subjectAltName=DNS:vpn.local"
  fi
  chgrp "$(id -gn hysteria)" "$HY2_DIR/server.key"
  chmod 640 "$HY2_DIR/server.key"
  echo "$port" > "$APP_DIR/hy2_port"
  # The server refuses an empty user list, so keep one placeholder whose password is never shared.
  [[ -s "$APP_DIR/hy2_users" ]] || (umask 077; echo "_placeholder $(openssl rand -hex 24)" > "$APP_DIR/hy2_users")
  systemctl enable hysteria-server
  hy2_write_config
  allow_port "$port" udp
  ok "Hysteria 2 ready on UDP $port."
}

add_hy2_client() {
  local name expiry pass pin link
  [[ -f "$APP_DIR/hy2_port" ]] || { err "Install Hysteria 2 first."; return 1; }
  name="$(ask 'Client name')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  awk -v n="$name" '$1==n{f=1} END{exit !f}' "$APP_DIR/hy2_users" && { err "Client exists."; return 1; }
  expiry="$(ask_expiry)"
  pass="$(openssl rand -hex 12)"
  echo "$name $pass" >> "$APP_DIR/hy2_users"
  hy2_write_config
  pin="$(openssl x509 -noout -fingerprint -sha256 -in "$HY2_DIR/server.crt" | cut -d= -f2 | tr -d ':')"
  link="hysteria2://$name:$pass@$SERVER_IP:$(cat "$APP_DIR/hy2_port")/?insecure=1&pinSHA256=$pin&sni=vpn.local#$name"
  (umask 077; echo "$link" > "$CLIENT_DIR/hy2-$name.txt")
  echo "$link"
  remember hy2 "$name" "$expiry"
  ok "Link saved: $CLIENT_DIR/hy2-$name.txt (expires $expiry)"
}

remove_hy2_client() {
  local name
  name="$(ask 'Client name to remove')"
  valid_name "$name" && awk -v n="$name" '$1==n{f=1} END{exit !f}' "$APP_DIR/hy2_users" || { err "Client not found."; return 1; }
  sed -i "/^$name /d" "$APP_DIR/hy2_users"
  hy2_write_config
  rm -f "$CLIENT_DIR/hy2-$name.txt"
  forget hy2 "$name"
  ok "Client $name removed."
}
