# xray module (sourced, not run directly)
xray_check_and_restart() {
  local candidate="$1"
  if ! xray run -test -format json -config "$candidate"; then
    rm -f "$candidate"; err "Xray rejected the new config; nothing changed."; return 1
  fi
  [[ -f "$XRAY_CONF" ]] && cp -a "$XRAY_CONF" "$XRAY_CONF.bak"
  # the group of the user that runs the xray service (nobody / xray / ...): a fixed "nogroup" gave "permission denied"
  local u g
  u="$(systemctl show -p User --value xray 2>/dev/null || true)"; [[ -n "$u" ]] || u=root
  g="$(id -gn "$u" 2>/dev/null || echo root)"
  install -m 640 -o root -g "$g" "$candidate" "$XRAY_CONF"
  rm -f "$candidate"
  systemctl enable xray
  systemctl restart xray
}

install_xray() {
  local installer port sni keys priv pub sid tmp
  warn "This runs the upstream XTLS installer script from GitHub as root."
  [[ "$AUTO" == 1 ]] || confirm "Continue?" || return 0
  apt_install curl unzip jq
  installer="$(mktemp)"
  curl -fsSL --proto '=https' --tlsv1.2 https://github.com/XTLS/Xray-install/raw/main/install-release.sh -o "$installer"
  bash "$installer" install
  rm -f "$installer"
  if [[ -f "$XRAY_CONF" ]] && jq -e '.inbounds[0].streamSettings.security=="reality"' "$XRAY_CONF" >/dev/null 2>&1; then
    warn "Existing REALITY config kept."
    systemctl restart xray
    return 0
  fi
  if [[ -f "$XRAY_CONF" ]] && jq -e '(.inbounds // []) | length > 0' "$XRAY_CONF" >/dev/null 2>&1; then
    confirm "Replace the existing Xray config (a backup is kept)?" || return 0
  fi
  port="$(ask 'Xray TCP port' '8443')"
  valid_port "$port" || { err "Invalid port."; return 1; }
  port_free "$port" tcp xray
  sni="$(ask 'REALITY target site (TLS 1.3 website)' 'www.microsoft.com')"
  [[ "$sni" =~ ^[A-Za-z0-9.-]+$ ]] || { err "Invalid hostname."; return 1; }
  keys="$(xray x25519)"
  # Output labels differ between Xray releases.
  priv="$(awk -F': *' '/^Private ?[Kk]ey/{print $2}' <<<"$keys")"
  pub="$(awk -F': *' '/^(Public ?[Kk]ey|Password)/{print $2}' <<<"$keys")"
  [[ -n "$priv" && -n "$pub" ]] || { err "Could not read x25519 keys."; return 1; }
  sid="$(openssl rand -hex 8)"
  tmp="$(mktemp --suffix=.json)"
  jq -n --argjson port "$port" --arg sni "$sni" --arg priv "$priv" --arg sid "$sid" '{
    log: {loglevel: "warning"},
    inbounds: [{
      listen: "0.0.0.0", port: $port, protocol: "vless",
      settings: {clients: [], decryption: "none"},
      streamSettings: {network: "tcp", security: "reality",
        realitySettings: {dest: ($sni + ":443"), serverNames: [$sni], privateKey: $priv, shortIds: [$sid]}}
    }],
    outbounds: [{protocol: "freedom", tag: "direct"}]
  }' > "$tmp"
  xray_check_and_restart "$tmp"
  echo "$pub" > "$APP_DIR/xray_public.key"
  allow_port "$port" tcp
  ok "Xray VLESS+REALITY ready. Add a client from the client menu."
}

# VLESS over WebSocket links (plain and SSL) for an existing client, for the app V2Ray tunnel.
# Needs the "vless-ws" inbound made by install_xrayws; does nothing when it is not there.
xrayws_write_links() {
  local name="$1" uuid="$2" port tls path enc
  jq -e '.inbounds[]? | select(.tag=="vless-ws")' "$XRAY_CONF" >/dev/null 2>&1 || return 0
  port="$(jq -r '.inbounds[] | select(.tag=="vless-ws") | .port' "$XRAY_CONF")"
  path="$(jq -r '.inbounds[] | select(.tag=="vless-ws") | .streamSettings.wsSettings.path' "$XRAY_CONF")"
  enc="${path//\//%2F}"
  tls="$(awk '/^\[xray-ws\]/{f=1} f && $1=="accept"{print $3; exit}' /etc/stunnel/stunnel.conf 2>/dev/null)"
  (umask 077; echo "vless://$uuid@$SERVER_IP:$port?encryption=none&security=none&type=ws&path=$enc#$name-ws" > "$CLIENT_DIR/xrayws-$name.txt")
  echo "WebSocket link : $(cat "$CLIENT_DIR/xrayws-$name.txt")"
  if [[ -n "$tls" ]]; then
    (umask 077; echo "vless://$uuid@$SERVER_IP:$tls?encryption=none&security=tls&type=ws&path=$enc&allowInsecure=1#$name-wss" > "$CLIENT_DIR/xraywss-$name.txt")
    echo "SSL WebSocket  : $(cat "$CLIENT_DIR/xraywss-$name.txt")"
  fi
}

add_xray_client() {
  local expiry name uuid tmp port sni sid pub link
  [[ -f "$APP_DIR/xray_public.key" && -f "$XRAY_CONF" ]] || { err "Install Xray with this installer first."; return 1; }
  name="$(ask 'Client name')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  jq -e --arg n "$name" '.inbounds[0].settings.clients[] | select(.email==$n)' "$XRAY_CONF" >/dev/null && { err "Client exists."; return 1; }
  expiry="$(ask_expiry)"
  uuid="$(xray uuid)"
  tmp="$(mktemp --suffix=.json)"
  # the same UUID also goes into the WebSocket inbound (no flow there) when install_xrayws made one
  jq --arg id "$uuid" --arg n "$name" '
    .inbounds[0].settings.clients += [{id:$id, email:$n, flow:"xtls-rprx-vision"}]
    | (.inbounds[] | select(.tag=="vless-ws") | .settings.clients) += [{id:$id, email:$n}]' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp"
  port="$(jq -r '.inbounds[0].port' "$XRAY_CONF")"
  sni="$(jq -r '.inbounds[0].streamSettings.realitySettings.serverNames[0]' "$XRAY_CONF")"
  sid="$(jq -r '.inbounds[0].streamSettings.realitySettings.shortIds[0]' "$XRAY_CONF")"
  pub="$(cat "$APP_DIR/xray_public.key")"
  link="vless://$uuid@$SERVER_IP:$port?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$sni&fp=chrome&pbk=$pub&sid=$sid&type=tcp#$name"
  (umask 077; echo "$link" > "$CLIENT_DIR/xray-$name.txt")
  echo "$link"
  xrayws_write_links "$name" "$uuid"
  remember xray "$name" "$expiry"
  ok "Link saved: $CLIENT_DIR/xray-$name.txt (expires $expiry)"
}

remove_xray_client() {
  local name tmp
  [[ -f "$XRAY_CONF" ]] || { err "Xray is not configured."; return 1; }
  name="$(ask 'Client name to remove')"
  valid_name "$name" && jq -e --arg n "$name" '.inbounds[0].settings.clients[] | select(.email==$n)' "$XRAY_CONF" >/dev/null || { err "Client not found."; return 1; }
  tmp="$(mktemp --suffix=.json)"
  jq --arg n "$name" '.inbounds |= map(if .settings.clients then .settings.clients |= map(select(.email!=$n)) else . end)' "$XRAY_CONF" > "$tmp"
  xray_check_and_restart "$tmp"
  rm -f "$CLIENT_DIR/xray-$name.txt" "$CLIENT_DIR/xrayws-$name.txt" "$CLIENT_DIR/xraywss-$name.txt"
  forget xray "$name"
  ok "Client $name removed."
}
