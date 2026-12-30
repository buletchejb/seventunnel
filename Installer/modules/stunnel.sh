# stunnel module (sourced, not run directly)
install_stunnel() {
  local port dest
  port="$(ask 'Stunnel TLS port' '443')"
  dest="$(ask 'Local SSH destination port' "$(ssh_port)")"
  valid_port "$port" && valid_port "$dest" || { err "Invalid port."; return 1; }
  port_free "$port" tcp stunnel
  apt_install stunnel4
  install -d -m 700 /etc/stunnel
  if [[ ! -f /etc/stunnel/stunnel.pem ]]; then
    (umask 077; openssl req -new -newkey rsa:2048 -x509 -days 825 -nodes \
      -out /etc/stunnel/stunnel.pem -keyout /etc/stunnel/stunnel.pem -subj "/CN=$(hostname)")
  fi
  [[ -f /etc/stunnel/stunnel.conf ]] && cp -a /etc/stunnel/stunnel.conf "/etc/stunnel/stunnel.conf.bak.$(date +%s)"
  cat > /etc/stunnel/stunnel.conf <<EOF
pid = /run/stunnel4/stunnel.pid
[ssh]
accept = $port
connect = 127.0.0.1:$dest
cert = /etc/stunnel/stunnel.pem
EOF
  [[ -f /etc/default/stunnel4 ]] && sed -i 's/^ENABLED=.*/ENABLED=1/' /etc/default/stunnel4
  systemctl enable stunnel4
  systemctl restart stunnel4
  allow_port "$port" tcp
  ok "Stunnel listening on $port, forwarding to SSH $dest (self-signed certificate)."
}
