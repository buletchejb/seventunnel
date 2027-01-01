# WireGuard module (sourced, not run directly)
# Kernel WireGuard, interface wg0, subnet WG_NET (default 10.9.0.0/24), UDP port WG_PORT (default 51820).
# Peers live in $APP_DIR/wg_users ("name publickey presharedkey ip"); wg0.conf is generated from it.
# The client file is a wg-quick .conf, which the app's IMPORT SERVER DETAILS (WireGuard) reads.
WG_DIR="/etc/wireguard"
WG_NET="${WG_NET:-10.9.0.0/24}"

wg_write_config() {
  local port tmp name pub psk ip
  port="$(cat "$APP_DIR/wg_port")"
  tmp="$(mktemp)"
  {
    printf '[Interface]\nAddress = %s/24\nListenPort = %s\nPrivateKey = %s\n' "$(cat "$APP_DIR/wg_server_ip")" "$port" "$(cat "$WG_DIR/server.key")"
    while IFS=' ' read -r name pub psk ip; do
      [[ -n "$name" ]] || continue
      printf '\n# %s\n[Peer]\nPublicKey = %s\nPresharedKey = %s\nAllowedIPs = %s/32\n' "$name" "$pub" "$psk" "$ip"
    done < "$APP_DIR/wg_users"
  } > "$tmp"
  install -m 600 "$tmp" "$WG_DIR/wg0.conf"
  rm -f "$tmp"
  if systemctl is-active --quiet wg-quick@wg0; then
    wg syncconf wg0 <(wg-quick strip wg0) || { warn "wg syncconf failed; restarting wg-quick@wg0 instead."; systemctl restart wg-quick@wg0; }
  else
    systemctl restart wg-quick@wg0
  fi
}

# Drop peers left by a failed "add" (no client file and no account record).
wg_prune_unfinished() {
  local name rest
  while IFS=' ' read -r -u 3 name rest; do
    [[ -n "$name" ]] || continue
    [[ -f "$CLIENT_DIR/wg-$name.conf" ]] && continue
    grep -q "^wg $name " "$APP_DIR/accounts" 2>/dev/null && continue
    sed -i "/^$name /d" "$APP_DIR/wg_users"
    warn "Removed unfinished WireGuard client: $name"
  done 3< <(cat "$APP_DIR/wg_users")
}

install_wireguard() {
  local port base
  port="$(ask 'WireGuard UDP port' "${WG_PORT:-$(cat "$APP_DIR/wg_port" 2>/dev/null || echo 51820)}")"
  valid_port "$port" || { err "Invalid port."; return 1; }
  [[ "$WG_NET" =~ ^([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})\.0/24$ ]] || { err "WG_NET must look like 10.9.0.0/24."; return 1; }
  base="${BASH_REMATCH[1]}"
  # Kernel WireGuard's socket has no process name, so on a re-run recognise our own wg0 here.
  [[ "$(wg show wg0 listen-port 2>/dev/null)" == "$port" ]] || port_free "$port" udp wg
  apt_install wireguard wireguard-tools iptables
  install -d -m 700 "$WG_DIR"
  if [[ ! -f "$WG_DIR/server.key" ]]; then
    (umask 077; wg genkey > "$WG_DIR/server.key")
  fi
  wg pubkey < "$WG_DIR/server.key" > "$WG_DIR/server.pub"
  echo "$port" > "$APP_DIR/wg_port"
  echo "$base.1" > "$APP_DIR/wg_server_ip"
  echo "$base.0/24" > "$APP_DIR/wg_net"
  touch "$APP_DIR/wg_users"; chmod 600 "$APP_DIR/wg_users"
  wg_prune_unfinished
  systemctl enable wg-quick@wg0
  wg_write_config
  enable_nat "$base.0/24"
  allow_port "$port" udp
  ok "WireGuard ready on UDP $port, subnet $base.0/24."
}

add_wg_client() {
  local name expiry priv pub psk ip base n file
  [[ -f "$APP_DIR/wg_port" ]] || { err "Install WireGuard first."; return 1; }
  name="$(ask 'Client name')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  awk -v n="$name" '$1==n{f=1} END{exit !f}' "$APP_DIR/wg_users" && { err "Client exists."; return 1; }
  expiry="$(ask_expiry)"
  base="$(cut -d. -f1-3 "$APP_DIR/wg_server_ip")"
  ip=""
  for n in $(seq 2 254); do
    awk -v a="$base.$n" '$4==a{f=1} END{exit f}' "$APP_DIR/wg_users" && { ip="$base.$n"; break; }
  done
  [[ -n "$ip" ]] || { err "No free address in the WireGuard subnet."; return 1; }
  priv="$(wg genkey)"; pub="$(wg pubkey <<<"$priv")"; psk="$(wg genpsk)"
  echo "$name $pub $psk $ip" >> "$APP_DIR/wg_users"
  wg_write_config
  file="$CLIENT_DIR/wg-$name.conf"
  (umask 077; {
    printf '[Interface]\nPrivateKey = %s\nAddress = %s/32\nDNS = 1.1.1.1\nMTU = 1280\n\n' "$priv" "$ip"
    printf '[Peer]\nPublicKey = %s\nPresharedKey = %s\nEndpoint = %s:%s\nAllowedIPs = 0.0.0.0/0\nPersistentKeepalive = 25\n' \
      "$(cat "$WG_DIR/server.pub")" "$psk" "$SERVER_IP" "$(cat "$APP_DIR/wg_port")"
  } > "$file")
  cat "$file"
  remember wg "$name" "$expiry"
  ok "Config saved: $file (expires $expiry)"
}

remove_wg_client() {
  local name
  name="$(ask 'Client name to remove')"
  valid_name "$name" && awk -v n="$name" '$1==n{f=1} END{exit !f}' "$APP_DIR/wg_users" || { err "Client not found."; return 1; }
  sed -i "/^$name /d" "$APP_DIR/wg_users"
  wg_write_config
  rm -f "$CLIENT_DIR/wg-$name.conf"
  forget wg "$name"
  ok "Client $name removed."
}
