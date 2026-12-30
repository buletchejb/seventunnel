# 24-hour trial accounts (sourced, not run directly)
add_trial() {
  local type name pass expiry day
  type="$(ask 'Trial type (ssh/ovpn/hy2/zivpn/xray/trojan/ss/wg)' 'ssh')"
  [[ "$type" =~ ^(ssh|ovpn|hy2|zivpn|xray|trojan|ss|wg)$ ]] || { err "Invalid type."; return 1; }
  name="trial-$(openssl rand -hex 3)"
  expiry="$(date -d '+24 hours' +%FT%R)"
  case "$type" in
    ssh)
      pass="$(openssl rand -hex 6)"
      day="$(date -d '+2 days' +%F)"  # backstop; the timer removes it after 24 hours
      grep -qx '/bin/false' /etc/shells || echo '/bin/false' >> /etc/shells
      getent group uvpn >/dev/null || groupadd uvpn
      useradd -M -s /bin/false -G uvpn -e "$day" "$name"
      remember ssh "$name" "$expiry" no
      echo "$name:$pass" | chpasswd
      (umask 077; printf 'Username: %s\nPassword: %s\nExpires: %s\n' "$name" "$pass" "$expiry" > "$CLIENT_DIR/ssh-$name.txt")
      echo "Server: $SERVER_IP"
      cat "$CLIENT_DIR/ssh-$name.txt";;
    ovpn) add_ovpn_client <<<"$name"$'\n1d'; remember ovpn "$name" "$expiry";;
    hy2)  add_hy2_client  <<<"$name"$'\n1d'; remember hy2  "$name" "$expiry";;
    zivpn) add_zivpn_client <<<"$name"$'\n1d'; remember zivpn "$name" "$expiry";;
    trojan) add_trojan_client <<<"$name"$'\n1d'; remember trojan "$name" "$expiry";;
    ss) add_ss_client <<<"$name"$'\n1d'; remember ss "$name" "$expiry";;
    wg) add_wg_client <<<"$name"$'\n1d'; remember wg "$name" "$expiry";;
    xray) add_xray_client <<<"$name"$'\n1d'; remember xray "$name" "$expiry";;
  esac
  ok "Trial $type account $name is valid until $expiry."
}
