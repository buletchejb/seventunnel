# openvpn module (sourced, not run directly)
install_openvpn() {
  local port proto
  if [[ ! -f "$OVPN_DIR/server.conf" ]]; then
    port="$(ask 'OpenVPN port' '1194')"
    valid_port "$port" || { err "Invalid port."; return 1; }
    proto="$(ask 'Transport (udp/tcp)' 'udp')"
    [[ "$proto" == udp || "$proto" == tcp ]] || { err "Choose udp or tcp."; return 1; }
    port_free "$port" "$proto" openvpn
  else
    warn "Existing server.conf found; keeping its port and protocol."
    port="$(awk '$1=="port"{print $2}' "$OVPN_DIR/server.conf")"
    proto="$(awk '$1=="proto"{print $2}' "$OVPN_DIR/server.conf")"
  fi
  # no recommended packages: they pull pcscd (smart cards), whose service fails on a VPS and prints errors
  apt_install --no-install-recommends openvpn easy-rsa
  install -d -m 755 "$OVPN_DIR"
  install -d -m 700 "$RSA_DIR"

  if [[ ! -f "$OVPN_DIR/server.conf" ]]; then
    cp -r /usr/share/easy-rsa/. "$RSA_DIR/"
    cd "$RSA_DIR"
    export EASYRSA_BATCH=1
    [[ -d pki ]] || ./easyrsa init-pki
    [[ -f pki/ca.crt ]] || ./easyrsa build-ca nopass
    [[ -f pki/issued/server.crt ]] || ./easyrsa build-server-full server nopass
    [[ -f pki/dh.pem ]] || ./easyrsa gen-dh
    EASYRSA_CRL_DAYS=3650 ./easyrsa gen-crl
    openvpn --genkey secret ta.key
    install -m 644 pki/ca.crt pki/issued/server.crt pki/dh.pem pki/crl.pem "$OVPN_DIR/"
    install -m 600 pki/private/server.key ta.key "$OVPN_DIR/"
    cat > "$OVPN_DIR/server.conf" <<EOF
port $port
proto $proto
dev tun
user nobody
group nogroup
persist-key
persist-tun
topology subnet
server 10.8.0.0 255.255.255.0
push "redirect-gateway def1 bypass-dhcp"
push "dhcp-option DNS 1.1.1.1"
push "dhcp-option DNS 8.8.8.8"
keepalive 10 120
data-ciphers AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305
auth SHA256
tls-crypt ta.key
ca ca.crt
cert server.crt
key server.key
dh dh.pem
crl-verify crl.pem
remote-cert-tls client
verb 3
EOF
  else
    grep -q 'redirect-gateway' "$OVPN_DIR/server.conf" || \
      warn "Old config does not push a default route or DNS. Back it up, remove it, and rerun to regenerate."
  fi
  enable_nat "$OVPN_NET"
  systemctl enable openvpn-server@server
  systemctl restart openvpn-server@server
  allow_port "$port" "$proto"
  ok "OpenVPN ready. Use the client menu to create .ovpn profiles."
}

add_ovpn_client() {
  local expiry name port proto out
  [[ -f "$OVPN_DIR/server.conf" && -f "$RSA_DIR/pki/ca.crt" ]] || { err "Install OpenVPN first."; return 1; }
  name="$(ask 'Client name')"
  valid_name "$name" && [[ "$name" != server ]] || { err "Invalid name."; return 1; }
  cd "$RSA_DIR"
  [[ ! -f "pki/issued/$name.crt" ]] || { err "Client already exists."; return 1; }
  expiry="$(ask_expiry)"
  EASYRSA_BATCH=1 EASYRSA_CERT_EXPIRE=3650 ./easyrsa build-client-full "$name" nopass
  port="$(awk '$1=="port"{print $2}' "$OVPN_DIR/server.conf")"
  proto="$(awk '$1=="proto"{print $2}' "$OVPN_DIR/server.conf")"
  out="$CLIENT_DIR/$name.ovpn"
  (
    umask 077
    {
      cat <<EOF
client
dev tun
proto $proto
remote $SERVER_IP $port
resolv-retry infinite
nobind
persist-key
persist-tun
remote-cert-tls server
data-ciphers AES-256-GCM:AES-128-GCM:CHACHA20-POLY1305
auth SHA256
verb 3
EOF
      echo "<ca>"; cat pki/ca.crt; echo "</ca>"
      echo "<cert>"; openssl x509 -in "pki/issued/$name.crt"; echo "</cert>"
      echo "<key>"; cat "pki/private/$name.key"; echo "</key>"
      echo "<tls-crypt>"; cat "$OVPN_DIR/ta.key"; echo "</tls-crypt>"
    } > "$out"
  )
  remember ovpn "$name" "$expiry"
  tunnel_profile "$name"
  ok "Profile saved: $out (expires $expiry)"
}

revoke_ovpn_client() {
  local name
  name="$(ask 'Client name to revoke')"
  valid_name "$name" && [[ "$name" != server && -f "$RSA_DIR/pki/issued/$name.crt" ]] || { err "Client not found."; return 1; }
  cd "$RSA_DIR"
  EASYRSA_BATCH=1 ./easyrsa revoke "$name"
  EASYRSA_CRL_DAYS=3650 ./easyrsa gen-crl
  install -m 644 pki/crl.pem "$OVPN_DIR/crl.pem"
  grep -q '^crl-verify' "$OVPN_DIR/server.conf" || echo 'crl-verify crl.pem' >> "$OVPN_DIR/server.conf"
  chmod 755 "$OVPN_DIR"
  rm -f "$CLIENT_DIR/$name.ovpn" "$CLIENT_DIR/$name-tunnel.ovpn" "$CLIENT_DIR/$name-ws.ovpn" "$CLIENT_DIR/$name-tcp.ovpn"
  systemctl restart openvpn-server@server
  if [[ -f "$OVPN_DIR/tunnel.conf" ]]; then systemctl restart openvpn-server@tunnel; fi
  if [[ -f "$OVPN_DIR/tcp.conf" ]]; then systemctl restart openvpn-server@tcp; fi
  forget ovpn "$name"
  ok "Client $name revoked."
}
