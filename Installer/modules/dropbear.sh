# dropbear module (sourced, not run directly)
install_dropbear() {
  local port f=/etc/default/dropbear
  port="$(ask 'Dropbear port' '444')"
  valid_port "$port" || { err "Invalid port."; return 1; }
  port_free "$port" tcp dropbear
  apt_install dropbear
  touch "$f"
  cp -a "$f" "$f.bak.$(date +%s)"
  sed -i '/^#\?\(NO_START\|DROPBEAR_PORT\|DROPBEAR_EXTRA_ARGS\)=/d' "$f"
  printf 'NO_START=0\nDROPBEAR_PORT=%s\nDROPBEAR_EXTRA_ARGS=\n' "$port" >> "$f"
  systemctl enable dropbear
  systemctl restart dropbear
  allow_port "$port" tcp
  ok "Dropbear configured on port $port."
}
