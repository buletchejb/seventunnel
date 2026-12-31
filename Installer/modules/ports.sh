# Port list for the dashboard (sourced, not run directly)
# OPEN = a service is listening on this server. A provider (cloud) firewall cannot be seen from here.

# port_list : one "label port proto" line for each installed service
port_list() {
  local v
  echo "SSH $(ssh_port) tcp"
  v="$(sed -n 's/^DROPBEAR_PORT=//p' /etc/default/dropbear 2>/dev/null)"; [[ -z "$v" ]] || echo "Dropbear $v tcp"
  awk '/^\[/{s=substr($0,2,length($0)-2)} $1=="accept"{n=split($3,a,":"); print "SSL-" s, a[n], "tcp"}' /etc/stunnel/stunnel.conf 2>/dev/null
  v="$(awk '/^ExecStart=/{print $(NF-1)}' /etc/systemd/system/uvpn-ws.service 2>/dev/null)"; [[ -z "$v" ]] || echo "SSH-WS $v tcp"
  awk '$1=="port"{p=$2} $1=="proto"{q=$2} END{if(p) print "OVPN", p, (q ~ /^udp/ ? "udp" : "tcp")}' "$OVPN_DIR/server.conf" 2>/dev/null
  v="$(cat "$APP_DIR/ovpn_tcp_port" 2>/dev/null)"; [[ -z "$v" ]] || echo "OVPN-TCP $v tcp"
  v="$(cat "$APP_DIR/ovpn_ws_port" 2>/dev/null)"; [[ -z "$v" ]] || echo "OVPN-WS $v tcp"
  # Xray inbounds reachable from outside (localhost ones sit behind stunnel, listed above).
  jq -r '.inbounds[]? | select(.listen != "127.0.0.1") | "\(.tag // "Xray") \(.port) tcp"' "$XRAY_CONF" 2>/dev/null
  v="$(cat "$APP_DIR/hy2_port" 2>/dev/null)"; [[ -z "$v" ]] || echo "Hy2 $v udp"
  v="$(cat "$APP_DIR/ziv_port" 2>/dev/null)"; [[ -z "$v" ]] || echo "ZIVPN $v udp"
  v="$(cat "$APP_DIR/wg_port" 2>/dev/null)"; [[ -z "$v" ]] || echo "WireGrd $v udp"
  v="$(awk '$1=="http_port"{print $2; exit}' /etc/squid/squid.conf 2>/dev/null)"; [[ -z "$v" ]] || echo "Squid $v tcp"
  [[ ! -f "$APP_DIR/dnstt/domain" ]] || echo "SlowDNS 5300 udp"
  v="$(cat "$APP_DIR/udpgw_port" 2>/dev/null)"; [[ -z "$v" ]] || echo "UDPGW $v tcp"
}

port_open() {
  local flag=-lnt
  [[ "$2" == udp ]] && flag=-lnu
  [[ -n "$(ss -H "$flag" "sport = :$1" 2>/dev/null)" ]]
}

# show_ports [per_row] : udp ports are marked with "u"
show_ports() {
  local per="${1:-2}" label port proto shown state n=0 range
  while IFS=' ' read -r -u 3 label port proto; do
    shown="$port"; [[ "$proto" == udp ]] && shown="${port}u"
    if port_open "$port" "$proto"; then state="${GREEN}OPEN${NC}"; else state="${RED}SHUT${NC}"; fi
    printf ' %-8.8s %-6s %b ' "$label" "$shown" "$state"
    n=$((n+1)); (( n % per )) || echo
  done 3< <(port_list)
  (( n % per == 0 )) || echo
  range="$(cat "$APP_DIR/ziv_range" 2>/dev/null)"
  if [[ -n "$range" ]]; then
    if iptables -t nat -C PREROUTING -p udp --dport "${range/-/:}" -j REDIRECT --to-ports "$(cat "$APP_DIR/ziv_port")" 2>/dev/null; then
      state="${GREEN}OPEN${NC}"; else state="${RED}SHUT${NC}"; fi
    printf ' ZIVPN range %su %b\n' "$range" "$state"
  fi
}
