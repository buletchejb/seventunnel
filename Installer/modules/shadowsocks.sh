# Shadowsocks module (sourced, not run directly)
# Shadowsocks (AEAD, one password per account) on the existing Xray, for the app's Shadowsocks tunnel:
#   ss    : plain TCP(+UDP) on SS_PORT (default 8388)
#   ss-ws : WebSocket (v2ray-plugin compatible, mux off) on SS_WS_PORT (default 8390), path /ss
#   TLS   : SS_WSS_PORT (default 2098) - stunnel (stunnel.pem) forwards to the WebSocket port
SS_METHOD="chacha20-ietf-poly1305"

install_shadowsocks() {
  local port wsp wss path conf=/etc/stunnel/stunnel.conf tmp name
  [[ -f "$XRAY_CONF" ]] || { err "Install Xray first."; return 1; }
  has jq || apt_install jq
  path="${SS_WS_PATH:-/ss}"
  [[ "$path" =~ ^/[A-Za-z0-9._~-]*$ ]] || { err "Invalid WebSocket path."; return 1; }
  port="$(jq -r '.inbounds[]? | select(.tag=="ss") | .port' "$XRAY_CONF" 2>/dev/null | head -n1)"
  wsp="$(jq -r '.inbounds[]? | select(.tag=="ss-ws") | .port' "$XRAY_CONF" 2>/dev/null | head -n1)"
  if [[ -z "$port" ]]; then
    port="$(ask 'Shadowsocks TCP/UDP port' "${SS_PORT:-8388}")"
    valid_port "$port" || { err "Invalid port."; return 1; }
    port_free "$port" tcp xray
  fi
  if [[ -z "$wsp" ]]; then
    wsp="$(ask 'Shadowsocks WebSocket port (no TLS)' "${SS_WS_PORT:-8390}")"
    valid_port "$wsp" || { err "Invalid port."; return 1; }
    port_free "$wsp" tcp xray
  fi
  wss="$(stunnel_accept ss-wss)"
  if [[ -z "$wss" && -f "$conf" ]]; then
    wss="$(ask 'Shadowsocks SSL WebSocket port' "${SS_WSS_PORT:-2098}")"
    valid_port "$wss" || { err "Invalid port."; return 1; }
    port_free "$wss" tcp stunnel
  fi
  tmp="$(mktemp --suffix=.json)"
  jq --argjson port "$port" --argjson wsp "$wsp" --arg path "$path" --arg m "$SS_METHOD" --arg ph "$(openssl rand -hex 16)" '
    ((.inbounds[]? | select(.tag=="ss") | .settings.clients) // [{method: $m, password: $ph, email: "_placeholder"}]) as $cl
    | del(.inbounds[] | select(.tag=="ss" or .tag=="ss-ws"))
    | .inbounds += [
        {tag: "ss", listen: "0.0.0.0", port: $port, protocol: "shadowsocks", settings: {clients: $cl, network: "tcp,udp"},
         streamSettings: {network: "tcp", security: "none"}},
        {tag: "ss-ws", listen: "0.0.0.0", port: $wsp, protocol: "shadowsocks", settings: {clients: $cl, network: "tcp"},
         streamSettings: {network: "ws", security: "none", wsSettings: {path: $path}}}]' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp" || return 1
  allow_port "$port" tcp
  allow_port "$port" udp
  allow_port "$wsp" tcp
  if [[ -n "$wss" && -f "$conf" ]]; then
    stunnel_set ss-wss "$wss" "$wsp"
    systemctl restart stunnel4
    allow_port "$wss" tcp
  else
    warn "Stunnel is not installed: only the plain WebSocket port works."
  fi
  while read -r name; do
    [[ -n "$name" && "$name" != _placeholder ]] || continue
    ss_write_links "$name" "$(jq -r --arg n "$name" '.inbounds[] | select(.tag=="ss") | .settings.clients[] | select(.email==$n) | .password' "$XRAY_CONF")" >/dev/null
  done < <(jq -r '.inbounds[] | select(.tag=="ss") | .settings.clients[].email' "$XRAY_CONF")
  ok "Shadowsocks ready: TCP/UDP $port, WebSocket $wsp (path $path)${wss:+, SSL WebSocket $wss}."
}

ss_write_links() {
  local name="$1" pass="$2" port wsp wss path enc ui file="$CLIENT_DIR/ss-$1.txt"
  port="$(jq -r '.inbounds[] | select(.tag=="ss") | .port' "$XRAY_CONF")"
  wsp="$(jq -r '.inbounds[] | select(.tag=="ss-ws") | .port' "$XRAY_CONF")"
  path="$(jq -r '.inbounds[] | select(.tag=="ss-ws") | .streamSettings.wsSettings.path' "$XRAY_CONF")"
  wss="$(stunnel_accept ss-wss)"
  enc="${path//\//%2F}"
  ui="$(printf '%s' "$SS_METHOD:$pass" | base64 -w0 | tr '+/' '-_' | tr -d '=')"
  (umask 077; {
    echo "ss://$ui@$SERVER_IP:$port#$name"
    echo "ss://$ui@$SERVER_IP:$wsp/?plugin=v2ray-plugin%3Bpath%3D$enc%3Bmux%3D0#$name-ws"
    [[ -z "$wss" ]] || echo "ss://$ui@$SERVER_IP:$wss/?plugin=v2ray-plugin%3Btls%3Bpath%3D$enc%3Bmux%3D0#$name-wss"
  } > "$file")
  echo "Shadowsocks TCP       : $(sed -n 1p "$file")"
  echo "Shadowsocks WebSocket : $(sed -n 2p "$file")"
  [[ -z "$wss" ]] || echo "Shadowsocks SSL WS    : $(sed -n 3p "$file")"
}

add_ss_client() {
  local name expiry pass tmp
  jq -e '.inbounds[]? | select(.tag=="ss")' "$XRAY_CONF" >/dev/null 2>&1 || { err "Install Shadowsocks first."; return 1; }
  name="$(ask 'Client name')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  jq -e --arg n "$name" '.inbounds[] | select(.tag=="ss") | .settings.clients[] | select(.email==$n)' "$XRAY_CONF" >/dev/null && { err "Client exists."; return 1; }
  expiry="$(ask_expiry)"
  pass="$(openssl rand -hex 8)"
  tmp="$(mktemp --suffix=.json)"
  jq --arg p "$pass" --arg n "$name" --arg m "$SS_METHOD" '
    (.inbounds[] | select(.tag=="ss" or .tag=="ss-ws") | .settings.clients) += [{method: $m, password: $p, email: $n}]' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp" || return 1
  ss_write_links "$name" "$pass"
  remember ss "$name" "$expiry"
  ok "Links saved: $CLIENT_DIR/ss-$name.txt (expires $expiry)"
}

remove_ss_client() {
  local name tmp
  name="$(ask 'Client name to remove')"
  valid_name "$name" && jq -e --arg n "$name" '.inbounds[]? | select(.tag=="ss") | .settings.clients[] | select(.email==$n)' "$XRAY_CONF" >/dev/null 2>&1 || { err "Client not found."; return 1; }
  tmp="$(mktemp --suffix=.json)"
  jq --arg n "$name" '(.inbounds[] | select(.tag=="ss" or .tag=="ss-ws") | .settings.clients) |= map(select(.email!=$n))' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp" || return 1
  rm -f "$CLIENT_DIR/ss-$name.txt"
  forget ss "$name"
  ok "Client $name removed."
}
