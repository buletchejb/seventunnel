# stunnel module (sourced, not run directly)

# Some newer Debian / Ubuntu releases do not give a stunnel4.service (only an init script, or a template unit).
# Reload systemd first (an init script becomes a unit only after that); if there is still none, write our own.
ensure_stunnel_unit() {
  systemctl daemon-reload
  if systemctl cat stunnel4.service >/dev/null 2>&1; then return 0; fi
  local bin
  bin="$(command -v stunnel4 || command -v stunnel)" || { err "The stunnel program was not found."; return 1; }
  warn "No stunnel4.service in this system: creating one."
  cat > /etc/systemd/system/stunnel4.service <<EOF
[Unit]
Description=SSL tunnel for network daemons (SevenTunnel)
After=network.target

[Service]
Type=forking
RuntimeDirectory=stunnel4
PIDFile=/run/stunnel4/stunnel.pid
ExecStart=$bin /etc/stunnel/stunnel.conf
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
}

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
  ensure_stunnel_unit
  systemctl enable stunnel4
  systemctl restart stunnel4
  allow_port "$port" tcp
  ok "Stunnel listening on $port, forwarding to SSH $dest (self-signed certificate)."
}
