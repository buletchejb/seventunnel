# expiry and single-login enforcement (sourced, not run directly)
expire_accounts() {
  local type name expiry multi now fn pid
  [[ -f "$APP_DIR/accounts" ]] || return 0
  now="$(date +%FT%R)"
  while IFS=' ' read -r -u 3 type name expiry multi; do
    [[ "$expiry" > "$now" ]] && continue
    case "$type" in
      ssh)
        id "$name" >/dev/null 2>&1 || { forget ssh "$name"; continue; }
        usermod -e 1970-01-02 "$name"
        for pid in $(session_pids "$name"); do kill "$pid" 2>/dev/null || true; done
        pkill -KILL -u "$name" || true
        if [[ "$name" == trial-* ]] && userdel "$name"; then
          forget ssh "$name"; rm -f "$CLIENT_DIR/ssh-$name.txt"; msg "Expired trial removed: $name"
        fi
        continue;;
      ovpn) fn=revoke_ovpn_client;;
      hy2)  fn=remove_hy2_client;;
      zivpn) fn=remove_zivpn_client;;
      trojan) fn=remove_trojan_client;;
      ss) fn=remove_ss_client;;
      wg) fn=remove_wg_client;;
      xray) fn=remove_xray_client;;
      *) continue;;
    esac
    msg "Expired: $type $name"
    set +e; run "$fn" <<<"$name"
    set -e
  done 3< <(cat "$APP_DIR/accounts")
}

# PIDs of a user's live sessions. OpenSSH runs them as the user; Dropbear is matched from its log.
session_pids() {
  local user="$1" pid
  ps -u "$user" -o pid=,comm= 2>/dev/null | awk '$2 ~ /^sshd/{print $1}' || true
  { journalctl -t dropbear --since '-7 days' -o short 2>/dev/null || true; } |
    sed -n "s/.*dropbear\[\([0-9]*\)\].*auth succeeded for '$user' .*/\1/p" |
    while read -r pid; do
      if [[ "$(ps -o comm= -p "$pid" 2>/dev/null)" == dropbear ]]; then echo "$pid"; fi
    done
}

# Single-login users keep their oldest session; newer ones are disconnected.
limit_logins() {
  local type name expiry multi pid
  [[ -f "$APP_DIR/accounts" ]] || return 0
  while IFS=' ' read -r -u 3 type name expiry multi; do
    [[ "$type" == ssh && "$multi" == no ]] || continue
    session_pids "$name" | sort -u | while read -r pid; do
      echo "$(ps -o etimes= -p "$pid" 2>/dev/null | tr -d ' ') $pid"
    done | sort -k1,1nr | awk 'NR>1{print $2}' | while read -r pid; do
      kill "$pid" 2>/dev/null && log "Extra login of $name disconnected (pid $pid)" || true
    done
  done 3< <(cat "$APP_DIR/accounts")
}

install_timer() {
  cat > /etc/systemd/system/uvpn-limits.service <<EOF
[Unit]
Description=VPN account expiry and login limits

[Service]
Type=oneshot
ExecStart=/usr/local/lib/universal-vpn/commands/vpn-expire
EOF
  cat > /etc/systemd/system/uvpn-limits.timer <<'EOF'
[Unit]
Description=Run VPN account checks every minute

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min
AccuracySec=10s

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  systemctl enable --now uvpn-limits.timer
}

# Extends from the current expiry date, or from today if that date has passed.
renew_account() {
  local type name old multi base new line
  [[ -s "$APP_DIR/accounts" ]] || { err "No accounts on record."; return 1; }
  type="$(ask 'Account type (ssh/ovpn/hy2/zivpn/xray/trojan/ss/wg)' 'ssh')"
  [[ "$type" =~ ^(ssh|ovpn|hy2|zivpn|xray|trojan|ss|wg)$ ]] || { err "Invalid type."; return 1; }
  name="$(ask 'Account name')"
  valid_name "$name" || { err "Invalid name."; return 1; }
  line="$(awk -v t="$type" -v n="$name" '$1==t && $2==n' "$APP_DIR/accounts")"
  [[ -n "$line" ]] || { err "Not found. If it already expired and was removed, add it again."; return 1; }
  IFS=' ' read -r _ _ old multi <<<"$line"
  base="$(date +%F)"
  [[ "$old" > "$base" ]] && base="${old%%T*}"
  echo "Current expiry: $old"
  new="$(ask_expiry "$base")"
  if [[ "$type" == ssh ]]; then
    usermod -e "$new" "$name"
    [[ -f "$CLIENT_DIR/ssh-$name.txt" ]] && sed -i "s/^Expires: .*/Expires: $new/" "$CLIENT_DIR/ssh-$name.txt"
  fi
  remember "$type" "$name" "$new" "$multi"
  ok "$type account $name renewed until $new."
}
