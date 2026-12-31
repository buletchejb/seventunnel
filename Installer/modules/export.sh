# first accounts + downloadable package (sourced, not run directly)
BUNDLE=/root/vpn-clients.zip

first_accounts() {
  local pass
  if [[ -f "$OVPN_DIR/server.conf" && ! -f "$RSA_DIR/pki/issued/client1.crt" ]]; then
    set +e; run add_ovpn_client <<<$'client1\n30d'
    set -e
  fi
  if [[ -f "$APP_DIR/hy2_port" && ! -f "$CLIENT_DIR/hy2-client1.txt" ]]; then
    set +e; run add_hy2_client <<<$'client1\n30d'
    set -e
  fi
  if [[ -f "$APP_DIR/ziv_port" && ! -f "$CLIENT_DIR/zivpn-client1.txt" ]]; then
    set +e; run add_zivpn_client <<<$'client1\n30d'
    set -e
  fi
  if [[ -f "$APP_DIR/xray_public.key" && ! -f "$CLIENT_DIR/xray-client1.txt" ]]; then
    set +e; run add_xray_client <<<$'client1\n30d'
    set -e
  fi
  if jq -e '.inbounds[]? | select(.tag=="trojan-ws")' "$XRAY_CONF" >/dev/null 2>&1 && [[ ! -f "$CLIENT_DIR/trojan-client1.txt" ]]; then
    set +e; run add_trojan_client <<<$'client1\n30d'
    set -e
  fi
  if jq -e '.inbounds[]? | select(.tag=="ss")' "$XRAY_CONF" >/dev/null 2>&1 && [[ ! -f "$CLIENT_DIR/ss-client1.txt" ]]; then
    set +e; run add_ss_client <<<$'client1\n30d'
    set -e
  fi
  if [[ -f "$APP_DIR/wg_port" && ! -f "$CLIENT_DIR/wg-client1.conf" ]]; then
    set +e; run add_wg_client <<<$'client1\n30d'
    set -e
  fi
  if ! id vpnuser >/dev/null 2>&1; then
    pass="$(openssl rand -hex 8)"
    grep -qx '/bin/false' /etc/shells || echo '/bin/false' >> /etc/shells
    getent group uvpn >/dev/null || groupadd uvpn
    useradd -M -s /bin/false -G uvpn -e "$(date -d '+30 days' +%F)" vpnuser
    echo "vpnuser:$pass" | chpasswd
    remember ssh vpnuser "$(date -d '+30 days' +%F)" no
    (umask 077; printf 'Username: vpnuser\nPassword: %s\nExpires: %s\n' "$pass" "$(date -d '+30 days' +%F)" > "$CLIENT_DIR/ssh-vpnuser.txt")
  fi
}

conf_value() { [[ -f "$2" ]] && awk -v k="$1" '$1==k{v=$NF} END{print v}' "$2"; }

line() { printf '%-12s %-9s %s\n' "$1" "$(service_state "$2")" "$3"; }

export_files() {
  local out="$CLIENT_DIR/server-details.txt" f
  has zip || apt_install zip
  (
    umask 077
    {
      echo "SERVER IP: $SERVER_IP"
      echo
      line OpenSSH ssh "port $(ssh_port)/tcp"
      line Dropbear dropbear "port $(conf_value DROPBEAR_PORT <(tr '=' ' ' </etc/default/dropbear 2>/dev/null))/tcp"
      line Stunnel stunnel4 "port $(conf_value accept /etc/stunnel/stunnel.conf)/tcp (SSH over TLS)"
      line WebSocket uvpn-ws "port $(awk '/^ExecStart=/{split($0,a," "); print a[3]}' /etc/systemd/system/uvpn-ws.service 2>/dev/null)/tcp (SSL WebSocket: same port as Stunnel)"
      line OpenVPN openvpn-server@server "port $(conf_value port "$OVPN_DIR/server.conf")/$(conf_value proto "$OVPN_DIR/server.conf")"
      if [[ -f "$APP_DIR/ovpn_tcp_port" ]]; then line OVPN-TCP openvpn-server@tcp "port $(cat "$APP_DIR/ovpn_tcp_port")/tcp (*-tcp.ovpn)"; fi
      line OVPN-tunnel openvpn-server@tunnel "SSL port $(awk '/^\[ovpn\]/{f=1} f && $1=="accept"{print $3; exit}' /etc/stunnel/stunnel.conf 2>/dev/null)/tcp; SSH forward to 127.0.0.1:1195"
      line OVPN-WS uvpn-ws-ovpn "port $(cat "$APP_DIR/ovpn_ws_port" 2>/dev/null)/tcp; SSL: $(awk '/^\[ovpn-ws\]/{f=1} f && $1=="accept"{print $3; exit}' /etc/stunnel/stunnel.conf 2>/dev/null)/tcp"
      printf '%-12s %-9s %s\n' OVPN-SSH-WS "$({ systemctl is-active --quiet uvpn-ws && systemctl is-active --quiet openvpn-server@tunnel; } && echo ACTIVE || echo INACTIVE)" \
        "port $(awk '/^ExecStart=/{split($0,a," "); print a[3]}' /etc/systemd/system/uvpn-ws.service 2>/dev/null)/tcp (SSH WebSocket) -> SSH $(ssh_port)/tcp -> OpenVPN 127.0.0.1:1195; login = SSH account"
      line Hysteria2 hysteria-server "port $(cat "$APP_DIR/hy2_port" 2>/dev/null)/udp"
      line ZIVPN uvpn-zivpn "UDP $(cat "$APP_DIR/ziv_range" 2>/dev/null) -> $(cat "$APP_DIR/ziv_port" 2>/dev/null) (Hysteria v1), obfs $(cat "$APP_DIR/ziv_obfs" 2>/dev/null)"
      line Xray xray "port $(jq -r '.inbounds[0].port' "$XRAY_CONF" 2>/dev/null)/tcp (VLESS + REALITY)"
      if jq -e '.inbounds[]? | select(.tag=="vless-ws")' "$XRAY_CONF" >/dev/null 2>&1; then
        line Xray-WS xray "port $(jq -r '.inbounds[] | select(.tag=="vless-ws") | .port' "$XRAY_CONF")/tcp (VLESS WebSocket); SSL: $(awk '/^\[xray-ws\]/{f=1} f && $1=="accept"{print $3; exit}' /etc/stunnel/stunnel.conf 2>/dev/null)/tcp"
      fi
      if jq -e '.inbounds[]? | select(.tag=="trojan-ws")' "$XRAY_CONF" >/dev/null 2>&1; then
        line Trojan xray "WebSocket+TLS $(stunnel_accept trojan-ws)/tcp (path /trojan), plain TLS $(stunnel_accept trojan-tls)/tcp"
      fi
      if jq -e '.inbounds[]? | select(.tag=="ss")' "$XRAY_CONF" >/dev/null 2>&1; then
        line Shadowsocks xray "TCP/UDP $(jq -r '.inbounds[] | select(.tag=="ss") | .port' "$XRAY_CONF"), WebSocket $(jq -r '.inbounds[] | select(.tag=="ss-ws") | .port' "$XRAY_CONF"), SSL WS $(stunnel_accept ss-wss)"
      fi
      if [[ -f "$APP_DIR/wg_port" ]]; then line WireGuard wg-quick@wg0 "UDP $(cat "$APP_DIR/wg_port")"; fi
      if [[ -f "$APP_DIR/udpgw_port" ]]; then line UDPGW uvpn-udpgw "127.0.0.1:$(cat "$APP_DIR/udpgw_port") (UDP gateway for SSH / ZIVPN clients)"; fi
      line Squid squid "port $(conf_value http_port /etc/squid/squid.conf)/tcp (to this server only, unless SQUID_ALLOW)"
      line SlowDNS uvpn-dnstt "port 53/udp; NS: $(cat "$APP_DIR/dnstt/domain" 2>/dev/null); pubkey: $(cat "$APP_DIR/dnstt/server.pub" 2>/dev/null)"
      if [[ -f "$CLIENT_DIR/ssh-vpnuser.txt" ]]; then
        echo; echo "SSH ACCOUNT (OpenSSH, Dropbear, Stunnel)"; cat "$CLIENT_DIR/ssh-vpnuser.txt"
      fi
      for f in "$CLIENT_DIR"/xray*.txt; do
        [[ -f "$f" ]] || continue
        echo; echo "V2RAY/XRAY LINK (${f##*/})"; cat "$f"
      done
      for f in "$CLIENT_DIR"/hy2-*.txt; do
        [[ -f "$f" ]] || continue
        echo; echo "HYSTERIA 2 LINK (${f##*/})"; cat "$f"
      done
      for f in "$CLIENT_DIR"/zivpn-*.txt; do
        [[ -f "$f" ]] || continue
        echo; echo "ZIVPN ACCOUNT (${f##*/})"; cat "$f"
      done
      for f in "$CLIENT_DIR"/trojan-*.txt "$CLIENT_DIR"/ss-*.txt; do
        [[ -f "$f" ]] || continue
        echo; echo "TROJAN / SHADOWSOCKS LINKS (${f##*/})"; cat "$f"
      done
      for f in "$CLIENT_DIR"/wg-*.conf; do
        [[ -f "$f" ]] || continue
        echo; echo "WIREGUARD CONFIG (${f##*/})"; cat "$f"
      done
      echo
      echo "FILES: *.ovpn = OpenVPN, *-tunnel.ovpn = OpenVPN over SSL/SSH (also the profile for OpenVPN over SSH WebSocket in other apps), *-ws.ovpn = OpenVPN over WebSocket, hy2-*.txt = Hysteria 2 link, xray-*.txt = V2Ray REALITY link, xrayws-*.txt / xraywss-*.txt = VLESS WebSocket link (the app V2Ray tunnel)"
    } > "$out"
    rm -f "$BUNDLE"
    cd "$CLIENT_DIR" && zip -q -r "$BUNDLE" .
  )
  echo
  cat "$out"
  echo
  ok "Download package: $BUNDLE"
  echo "On your computer run (change the port or user if yours differ):"
  echo "  scp -P $(ssh_port) root@$SERVER_IP:$BUNDLE ."
}
