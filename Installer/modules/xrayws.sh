# Xray VLESS over WebSocket, plain and SSL (sourced, not run directly)
# A second inbound ("vless-ws") next to the REALITY one, for the app V2Ray tunnel: it speaks VLESS + WebSocket
# (bug host / Host header / SNI tweaks), not REALITY. Every REALITY client gets the same UUID here (no flow).
#   plain  : XRAY_WS_PORT  (default 8880)  - Xray listens on it directly
#   SSL    : XRAY_WSS_PORT (default 2053)  - stunnel (stunnel.pem) forwards to the plain port
install_xrayws() {
  local port tls path conf=/etc/stunnel/stunnel.conf tmp name id
  [[ -f "$XRAY_CONF" ]] || { err "Install Xray first."; return 1; }
  has jq || apt_install jq
  path="${XRAY_WS_PATH:-/vless}"
  [[ "$path" =~ ^/[A-Za-z0-9._~-]*$ ]] || { err "Invalid WebSocket path."; return 1; }
  # keep the ports of an existing WebSocket inbound so running this again changes nothing
  port="$(jq -r '.inbounds[]? | select(.tag=="vless-ws") | .port' "$XRAY_CONF" 2>/dev/null | head -n1)"
  if [[ -z "$port" ]]; then
    port="$(ask 'Xray WebSocket port (no TLS)' "${XRAY_WS_PORT:-8880}")"
    valid_port "$port" || { err "Invalid port."; return 1; }
    port_free "$port" tcp xray
  fi
  tls="$(awk '/^\[xray-ws\]/{f=1} f && $1=="accept"{print $3; exit}' "$conf" 2>/dev/null)"
  if [[ -z "$tls" ]]; then
    tls="$(ask 'Xray SSL WebSocket port' "${XRAY_WSS_PORT:-2053}")"
    valid_port "$tls" || { err "Invalid port."; return 1; }
    port_free "$tls" tcp stunnel
  fi

  tmp="$(mktemp --suffix=.json)"
  jq --argjson port "$port" --arg path "$path" '
    del(.inbounds[] | select(.tag=="vless-ws"))
    | .inbounds += [{
        tag: "vless-ws", listen: "0.0.0.0", port: $port, protocol: "vless",
        settings: {clients: ([.inbounds[0].settings.clients[]? | {id, email}]), decryption: "none"},
        streamSettings: {network: "ws", security: "none", wsSettings: {path: $path}}
      }]' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp" || return 1
  allow_port "$port" tcp

  if [[ -f "$conf" ]]; then
    # drop only our own section, then add it again
    awk '/^\[/{skip=($0=="[xray-ws]")} !skip' "$conf" > "$conf.new" && cat "$conf.new" > "$conf"
    rm -f "$conf.new"
    printf '[xray-ws]\naccept = %s\nconnect = 127.0.0.1:%s\ncert = /etc/stunnel/stunnel.pem\n' "$tls" "$port" >> "$conf"
    systemctl restart stunnel4
    allow_port "$tls" tcp
    ok "Xray SSL WebSocket on port $tls."
  else
    warn "Stunnel is not installed: only the plain WebSocket port works."
  fi

  # links for the clients that already exist
  while IFS=' ' read -r name id; do
    [[ -n "$name" && -n "$id" ]] || continue
    xrayws_write_links "$name" "$id" >/dev/null
  done < <(jq -r '.inbounds[0].settings.clients[]? | "\(.email) \(.id)"' "$XRAY_CONF")
  ok "Xray VLESS WebSocket on port $port (path $path)."
}
