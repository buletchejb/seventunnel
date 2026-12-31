# ZIVPN module (sourced, not run directly)
# A ZIVPN account is a Hysteria v1 account: QUIC over UDP, an obfuscation word, one password per account, and a UDP port range
# that iptables redirects to the one port the server listens on. The server is the OFFICIAL Hysteria v1.3.5 binary
# (apernet/hysteria), installed as /usr/local/bin/zivpn-hysteria so it never clashes with the Hysteria 2 binary.
# Users live in $APP_DIR/ziv_users ("name password"); config.json is generated from it.
ZIV_DIR="/etc/zivpn"
ZIV_BIN="/usr/local/bin/zivpn-hysteria"
ZIV_VERSION="${ZIV_VERSION:-v1.3.5}"

ziv_write_config() {
  local port obfs tmp pw
  port="$(cat "$APP_DIR/ziv_port")"
  obfs="$(cat "$APP_DIR/ziv_obfs")"
  pw="$(awk '{print $2}' "$APP_DIR/ziv_users" | jq -R . | jq -s .)"
  tmp="$(mktemp)"
  jq -n --arg listen ":$port" --arg cert "$ZIV_DIR/server.crt" --arg key "$ZIV_DIR/server.key" --arg obfs "$obfs" --argjson pw "$pw" '{
    listen: $listen, protocol: "udp", cert: $cert, key: $key,
    up_mbps: 100, down_mbps: 100, disable_udp: false, obfs: $obfs,
    auth: {mode: "passwords", config: $pw}}' > "$tmp"
  install -m 600 "$tmp" "$ZIV_DIR/config.json"
  rm -f "$tmp"
  systemctl restart uvpn-zivpn
}

install_zivpn() {
  local port range obfs asset url p lo hi excluded
  local -a busy=()
  port="$(ask 'ZIVPN server UDP port (the range below is redirected here)' "${ZIV_PORT:-$(cat "$APP_DIR/ziv_port" 2>/dev/null || echo 5667)}")"
  valid_port "$port" || { err "Invalid port."; return 1; }
  range="$(ask 'ZIVPN UDP port range for the clients (a-b)' "${ZIV_RANGE:-$(cat "$APP_DIR/ziv_range" 2>/dev/null || echo 6000-19999)}")"
  [[ "$range" =~ ^([0-9]{1,5})-([0-9]{1,5})$ ]] || { err "Use a range like 6000-19999."; return 1; }
  lo="${BASH_REMATCH[1]}"; hi="${BASH_REMATCH[2]}"
  valid_port "$lo" && valid_port "$hi" && (( lo < hi )) || { err "Invalid range."; return 1; }
  obfs="$(ask 'ZIVPN obfuscation word' "${ZIV_OBFS:-$(cat "$APP_DIR/ziv_obfs" 2>/dev/null || echo zivpn)}")"
  [[ "$obfs" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || { err "Obfuscation: letters, digits, . _ - (max 32)."; return 1; }
  # Other UDP services inside the range (e.g. Shadowsocks on 8388) are excluded from the redirect, so they keep working.
  while read -r p; do
    (( p >= lo && p <= hi && p != port )) && busy+=("$p")
  done < <(ss -H -lnu | awk '{n=split($4,a,":"); print a[n]}' | sort -un)
  excluded="$(printf ' %s' "${busy[@]}")"
  if (( ${#busy[@]} )); then
    warn "UDP ports already in use inside $range are left out of the redirect:$excluded"
  fi
  port_free "$port" udp zivpn-hyster

  apt_install curl openssl iptables jq
  case "$(dpkg --print-architecture)" in
    amd64) asset=hysteria-linux-amd64;; arm64) asset=hysteria-linux-arm64;;
    *) err "Unsupported CPU for the Hysteria v1 binary: $(dpkg --print-architecture)"; return 1;;
  esac
  url="${ZIV_BIN_URL:-https://github.com/apernet/hysteria/releases/download/$ZIV_VERSION/$asset}"
  msg "Downloading $url"
  curl -fsSL --proto '=https' --tlsv1.2 -o "$ZIV_BIN.new" "$url"
  chmod 755 "$ZIV_BIN.new"
  "$ZIV_BIN.new" --version >/dev/null 2>&1 || { rm -f "$ZIV_BIN.new"; err "The downloaded file does not run on this server."; return 1; }
  mv -f "$ZIV_BIN.new" "$ZIV_BIN"
  msg "zivpn-hysteria sha256: $(sha256sum "$ZIV_BIN" | cut -d' ' -f1)"

  install -d -m 700 "$ZIV_DIR"
  if [[ ! -f "$ZIV_DIR/server.crt" ]]; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
      -keyout "$ZIV_DIR/server.key" -out "$ZIV_DIR/server.crt" -subj "/CN=zivpn.local" -addext "subjectAltName=DNS:zivpn.local"
    chmod 600 "$ZIV_DIR/server.key"
  fi
  echo "$port" > "$APP_DIR/ziv_port"
  echo "${lo}-${hi}" > "$APP_DIR/ziv_range"
  echo "$obfs" > "$APP_DIR/ziv_obfs"
  # The server refuses an empty password list, so keep one placeholder whose password is never shared.
  [[ -s "$APP_DIR/ziv_users" ]] || (umask 077; echo "_placeholder $(openssl rand -hex 24)" > "$APP_DIR/ziv_users")

  cat > /etc/systemd/system/uvpn-zivpn.service <<UNIT
[Unit]
Description=ZIVPN (Hysteria v1) server
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$ZIV_BIN server --config $ZIV_DIR/config.json
WorkingDirectory=$ZIV_DIR
Restart=on-failure
RestartSec=3
LimitNOFILE=65535
NoNewPrivileges=yes
ProtectSystem=full
ProtectHome=yes
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
UNIT
  # UDP port range -> server port, restored at boot.
  cat > /usr/local/sbin/uvpn-zivpn-nat <<'SCRIPT'
#!/bin/sh
# usage: uvpn-zivpn-nat LO:HI PORT [EXCLUDED_PORT...]
set -e
range="$1"; port="$2"; shift 2
for p in "$@"; do
  iptables -t nat -C PREROUTING -p udp --dport "$p" -j ACCEPT 2>/dev/null || iptables -t nat -I PREROUTING -p udp --dport "$p" -j ACCEPT
done
iptables -t nat -C PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$port" 2>/dev/null || iptables -t nat -A PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$port"
SCRIPT
  chmod 755 /usr/local/sbin/uvpn-zivpn-nat
  cat > /etc/systemd/system/uvpn-zivpn-nat.service <<UNIT
[Unit]
Description=ZIVPN UDP port range redirect
After=network-online.target ufw.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/uvpn-zivpn-nat ${lo}:${hi} $port$excluded
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable uvpn-zivpn uvpn-zivpn-nat
  systemctl restart uvpn-zivpn-nat
  ziv_write_config
  allow_port "$port" udp
  allow_port "${lo}:${hi}" udp
  ok "ZIVPN ready: UDP ${lo}-${hi} -> $port, obfuscation '$obfs'."
}

add_zivpn_client() {
  local name expiry pass file range obfs
  [[ -f "$APP_DIR/ziv_port" ]] || { err "Install ZIVPN first."; return 1; }
  name="$(ask 'Client name')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  awk -v n="$name" '$1==n{f=1} END{exit !f}' "$APP_DIR/ziv_users" && { err "Client exists."; return 1; }
  expiry="$(ask_expiry)"
  pass="$(openssl rand -hex 6)"
  echo "$name $pass" >> "$APP_DIR/ziv_users"
  ziv_write_config
  range="$(cat "$APP_DIR/ziv_range")"; obfs="$(cat "$APP_DIR/ziv_obfs")"
  file="$CLIENT_DIR/zivpn-$name.txt"
  # The same text a ZIVPN panel gives; SevenTunnel's IMPORT SERVER DETAILS (ZIVPN) reads it.
  (umask 077; {
    echo "ZIVPN UDP account"
    echo "========================================"
    echo "Username: $name"
    echo "Expires:  $expiry"
    echo
    echo "[Credentials]"
    echo "Password: $pass"
    echo
    echo "[Connection]"
    echo "Server: $SERVER_IP"
    echo "UDP port range: $range"
    echo "Obfuscation: $obfs"
  } > "$file")
  cat "$file"
  remember zivpn "$name" "$expiry"
  ok "Account saved: $file (expires $expiry)"
}

remove_zivpn_client() {
  local name
  name="$(ask 'Client name to remove')"
  valid_name "$name" && awk -v n="$name" '$1==n{f=1} END{exit !f}' "$APP_DIR/ziv_users" || { err "Client not found."; return 1; }
  sed -i "/^$name /d" "$APP_DIR/ziv_users"
  ziv_write_config
  rm -f "$CLIENT_DIR/zivpn-$name.txt"
  forget zivpn "$name"
  ok "Client $name removed."
}
