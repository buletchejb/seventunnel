# one account for all protocols (sourced, not run directly)
USER_ZIPS=/root/vpn-users

add_all() {
  local name valid expiry multi=no pass t fn rc failed="" dir
  name="$(ask 'Username')"
  valid_name "$name" && [[ "$name" != server ]] || { err "Use lowercase letters, digits, _ or -."; return 1; }
  if id "$name" >/dev/null 2>&1 || awk -v n="$name" '$2==n{f=1} END{exit !f}' "$APP_DIR/accounts" 2>/dev/null; then
    err "Name already in use."; return 1
  fi
  valid="$(ask 'Validity: days (7 or 7d) or months (1m)' '30d')"
  expiry="$(ask_expiry <<<"$valid")"
  if confirm "Allow SSH multi-login?"; then multi=yes; fi

  pass="$(openssl rand -hex 8)"
  grep -qx '/bin/false' /etc/shells || echo '/bin/false' >> /etc/shells
  getent group uvpn >/dev/null || groupadd uvpn
  useradd -M -s /bin/false -G uvpn -e "$expiry" "$name"
  remember ssh "$name" "$expiry" "$multi"
  echo "$name:$pass" | chpasswd
  (umask 077; printf 'Username: %s\nPassword: %s\nExpires: %s\n' "$name" "$pass" "$expiry" > "$CLIENT_DIR/ssh-$name.txt")

  for t in ovpn:add_ovpn_client xray:add_xray_client hy2:add_hy2_client zivpn:add_zivpn_client trojan:add_trojan_client ss:add_ss_client wg:add_wg_client; do
    fn="${t#*:}"
    set +e; run "$fn" <<<"$name"$'\n'"$valid"; rc=$?; set -e
    (( rc == 0 )) || failed+=" ${t%%:*}"
  done

  has zip || apt_install zip
  install -d -m 700 "$USER_ZIPS"
  dir="$(mktemp -d)"
  for t in "$name.ovpn" "$name-tunnel.ovpn" "$name-ws.ovpn" "$name-tcp.ovpn" "xray-$name.txt" "xrayws-$name.txt" "xraywss-$name.txt" "hy2-$name.txt" "zivpn-$name.txt" "trojan-$name.txt" "ss-$name.txt" "wg-$name.conf"; do
    if [[ -f "$CLIENT_DIR/$t" ]]; then cp "$CLIENT_DIR/$t" "$dir/"; fi
  done
  {
    echo "SERVER: $SERVER_IP"
    cat "$CLIENT_DIR/ssh-$name.txt"
    echo
    echo "SSH $(ssh_port) | Dropbear 444 | SSL 443 | WebSocket 80 | SSL WebSocket 443"
    if [[ -f "$APP_DIR/ziv_range" ]]; then echo "ZIVPN UDP $(cat "$APP_DIR/ziv_range"), password in zivpn-$name.txt, obfuscation $(cat "$APP_DIR/ziv_obfs")"; fi
    echo "OpenVPN 1194/udp | SSL 992 | WebSocket 2082 | SSL WebSocket 2083"
    echo "Payload: GET / HTTP/1.1[crlf]Host: $SERVER_IP[crlf]Upgrade: websocket[crlf][crlf]"
    echo "OpenVPN over SSH WebSocket: app tweak HTTP + 'OpenVPN over SSH' (WebSocket port 80), login = the SSH account above."
    echo "  (other OpenVPN apps: SSH WebSocket + local forward to 127.0.0.1:1195, then $name-tunnel.ovpn)"
    if [[ -f "$APP_DIR/dnstt/domain" ]]; then
      echo
      echo "SlowDNS nameserver: $(cat "$APP_DIR/dnstt/domain")"
      echo "SlowDNS public key: $(cat "$APP_DIR/dnstt/server.pub")"
      echo "SlowDNS login: same SSH username and password"
    fi
  } > "$dir/account.txt"
  (umask 077; rm -f "$USER_ZIPS/$name.zip"; cd "$dir" && zip -q -r "$USER_ZIPS/$name.zip" .)
  cat "$dir/account.txt"
  rm -rf "$dir"
  [[ -z "$failed" ]] || { err "Not created:$failed. Fix the cause, then run del-all and add-all again."; return 1; }
  ok "Account $name ready until $expiry: $USER_ZIPS/$name.zip"
}

del_all() {
  local name type fn rc failed=""
  name="$(ask 'Username to delete')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  while IFS=' ' read -r -u 3 type fn; do
    set +e; run "$fn" <<<"$name"; rc=$?; set -e
    (( rc == 0 )) || failed+=" $type"
  done 3< <(awk -v n="$name" '
    BEGIN{f["ssh"]="delete_ssh_user"; f["ovpn"]="revoke_ovpn_client"; f["xray"]="remove_xray_client"; f["hy2"]="remove_hy2_client"; f["zivpn"]="remove_zivpn_client"; f["trojan"]="remove_trojan_client"; f["ss"]="remove_ss_client"; f["wg"]="remove_wg_client"}
    $2==n && ($1 in f){print $1, f[$1]}' "$APP_DIR/accounts")
  [[ -z "$failed" ]] || { err "Not removed:$failed"; return 1; }
  rm -f "$USER_ZIPS/$name.zip" "$CLIENT_DIR/ssh-$name.txt"
  ok "All accounts of $name removed."
}
