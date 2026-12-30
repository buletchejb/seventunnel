# Trojan module (sourced, not run directly)
# Two Trojan inbounds on the existing Xray, both wrapped in TLS by stunnel (stunnel.pem), for the app's Trojan tunnel:
#   trojan-ws  : TLS port TROJAN_WSS_PORT (default 2087) -> Xray 127.0.0.1:8887, WebSocket path /trojan
#   trojan-tls : TLS port TROJAN_TLS_PORT (default 2096) -> Xray 127.0.0.1:8886, plain Trojan (TLS only)
# One password per account. Needs Xray and Stunnel installed first.
TROJAN_WS_LOCAL=8887
TROJAN_TLS_LOCAL=8886

install_trojan() {
  local wss tls path conf=/etc/stunnel/stunnel.conf tmp name
  [[ -f "$XRAY_CONF" ]] || { err "Install Xray first."; return 1; }
  [[ -f "$conf" ]] || { err "Install Stunnel first (it wraps Trojan in TLS)."; return 1; }
  has jq || apt_install jq
  path="${TROJAN_WS_PATH:-/trojan}"
  [[ "$path" =~ ^/[A-Za-z0-9._~-]*$ ]] || { err "Invalid WebSocket path."; return 1; }
  wss="$(stunnel_accept trojan-ws)"; tls="$(stunnel_accept trojan-tls)"
  if [[ -z "$wss" ]]; then
    wss="$(ask 'Trojan WebSocket TLS port' "${TROJAN_WSS_PORT:-2087}")"
    valid_port "$wss" || { err "Invalid port."; return 1; }
    port_free "$wss" tcp stunnel
  fi
  if [[ -z "$tls" ]]; then
    tls="$(ask 'Trojan plain TLS port' "${TROJAN_TLS_PORT:-2096}")"
    valid_port "$tls" || { err "Invalid port."; return 1; }
    port_free "$tls" tcp stunnel
  fi
  tmp="$(mktemp --suffix=.json)"
  # the accounts of an earlier install are kept; an empty list is refused by some Xray releases, so keep a placeholder
  jq --arg path "$path" --argjson wl "$TROJAN_WS_LOCAL" --argjson tl "$TROJAN_TLS_LOCAL" --arg ph "$(openssl rand -hex 16)" '
    ((.inbounds[]? | select(.tag=="trojan-ws") | .settings.clients) // [{password: $ph, email: "_placeholder"}]) as $cl
    | del(.inbounds[] | select(.tag=="trojan-ws" or .tag=="trojan-tls"))
    | .inbounds += [
        {tag: "trojan-ws", listen: "127.0.0.1", port: $wl, protocol: "trojan", settings: {clients: $cl},
         streamSettings: {network: "ws", security: "none", wsSettings: {path: $path}}},
        {tag: "trojan-tls", listen: "127.0.0.1", port: $tl, protocol: "trojan", settings: {clients: $cl},
         streamSettings: {network: "tcp", security: "none"}}]' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp" || return 1
  stunnel_set trojan-ws "$wss" "$TROJAN_WS_LOCAL"
  stunnel_set trojan-tls "$tls" "$TROJAN_TLS_LOCAL"
  systemctl restart stunnel4
  allow_port "$wss" tcp
  allow_port "$tls" tcp
  while read -r name; do
    [[ -n "$name" && "$name" != _placeholder ]] || continue
    trojan_write_links "$name" "$(jq -r --arg n "$name" '.inbounds[] | select(.tag=="trojan-ws") | .settings.clients[] | select(.email==$n) | .password' "$XRAY_CONF")" >/dev/null
  done < <(jq -r '.inbounds[] | select(.tag=="trojan-ws") | .settings.clients[].email' "$XRAY_CONF")
  ok "Trojan ready: WebSocket+TLS on $wss (path $path), plain TLS on $tls."
}

trojan_write_links() {
  local name="$1" pass="$2" wss tls path enc file="$CLIENT_DIR/trojan-$1.txt"
  wss="$(stunnel_accept trojan-ws)"; tls="$(stunnel_accept trojan-tls)"
  path="$(jq -r '.inbounds[] | select(.tag=="trojan-ws") | .streamSettings.wsSettings.path' "$XRAY_CONF")"
  enc="${path//\//%2F}"
  (umask 077; {
    echo "trojan://$pass@$SERVER_IP:$wss?security=tls&type=ws&path=$enc&allowInsecure=1#$name-ws"
    echo "trojan://$pass@$SERVER_IP:$tls?security=tls&type=tcp&allowInsecure=1#$name-tls"
  } > "$file")
  echo "Trojan WebSocket+TLS : $(sed -n 1p "$file")"
  echo "Trojan plain TLS     : $(sed -n 2p "$file")"
}

add_trojan_client() {
  local name expiry pass tmp
  jq -e '.inbounds[]? | select(.tag=="trojan-ws")' "$XRAY_CONF" >/dev/null 2>&1 || { err "Install Trojan first."; return 1; }
  name="$(ask 'Client name')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  jq -e --arg n "$name" '.inbounds[] | select(.tag=="trojan-ws") | .settings.clients[] | select(.email==$n)' "$XRAY_CONF" >/dev/null && { err "Client exists."; return 1; }
  expiry="$(ask_expiry)"
  pass="$(openssl rand -hex 8)"
  tmp="$(mktemp --suffix=.json)"
  jq --arg p "$pass" --arg n "$name" '
    (.inbounds[] | select(.tag=="trojan-ws" or .tag=="trojan-tls") | .settings.clients) += [{password: $p, email: $n}]' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp" || return 1
  trojan_write_links "$name" "$pass"
  remember trojan "$name" "$expiry"
  ok "Links saved: $CLIENT_DIR/trojan-$name.txt (expires $expiry)"
}

remove_trojan_client() {
  local name tmp
  name="$(ask 'Client name to remove')"
  valid_name "$name" && jq -e --arg n "$name" '.inbounds[]? | select(.tag=="trojan-ws") | .settings.clients[] | select(.email==$n)' "$XRAY_CONF" >/dev/null 2>&1 || { err "Client not found."; return 1; }
  tmp="$(mktemp --suffix=.json)"
  jq --arg n "$name" '(.inbounds[] | select(.tag=="trojan-ws" or .tag=="trojan-tls") | .settings.clients) |= map(select(.email!=$n))' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp" || return 1
  rm -f "$CLIENT_DIR/trojan-$name.txt"
  forget trojan "$name"
  ok "Client $name removed."
}
