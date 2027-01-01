# Login banner shown in the VPN app's log (sourced, not run directly)
# Edit /etc/seventunnel-banner.html to change the design; a re-run keeps your file.
BANNER_FILE=/etc/seventunnel-banner.html

banner_html() {
  local text="SevenTunnel VPN" out="" i=0 k c
  local -a colors=('#FF3B30' '#FF9500' '#FFCC00' '#34C759' '#00C7BE' '#007AFF' '#AF52DE')
  for ((k=0; k<${#text}; k++)); do
    c="${text:k:1}"
    [[ "$c" == " " ]] && { out+=" "; continue; }
    out+="<font color=\"${colors[i % ${#colors[@]}]}\">$c</font>"
    i=$((i+1))
  done
  printf '<h2><b>%s</b></h2>\n<small><font color="#00C7BE">VPS Script Installer</font></small><br>\n' "$out"
}

install_banner() {
  local conf=/etc/ssh/sshd_config.d/99-seventunnel.conf f=/etc/default/dropbear
  [[ -f "$BANNER_FILE" ]] || banner_html > "$BANNER_FILE"
  chmod 644 "$BANNER_FILE"
  # OpenSSH: only VPN accounts (group uvpn) get it, so your root terminal does not show raw HTML.
  getent group uvpn >/dev/null || groupadd uvpn
  if grep -q '^Include /etc/ssh/sshd_config.d/' /etc/ssh/sshd_config; then
    printf 'Match Group uvpn\n  Banner %s\n' "$BANNER_FILE" > "$conf"
    sshd -t || { rm -f "$conf"; err "sshd rejected the banner setting; removed it."; return 1; }
    systemctl reload ssh
  else
    warn "sshd_config has no sshd_config.d include: OpenSSH banner skipped."
  fi
  if [[ -f "$f" ]]; then
    sed -i '/^DROPBEAR_EXTRA_ARGS=/d' "$f"
    echo "DROPBEAR_EXTRA_ARGS=\"-b $BANNER_FILE\"" >> "$f"
    systemctl restart dropbear
  fi
  ok "Login banner ready: $BANNER_FILE"
}
