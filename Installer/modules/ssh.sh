# ssh module (sourced, not run directly)
install_ssh() {
  apt_install openssh-server
  systemctl enable --now ssh 2>/dev/null || systemctl enable --now sshd
  ok "OpenSSH is installed. SSH port: $(ssh_port)"
}

# Tunnel-only accounts: port forwarding works, no shell.
add_ssh_user() {
  local user expiry multi=no
  user="$(ask 'New username')"
  valid_name "$user" || { err "Use lowercase letters, digits, _ or -."; return 1; }
  id "$user" >/dev/null 2>&1 && { err "User already exists."; return 1; }
  expiry="$(ask_expiry)"
  if confirm "Allow multi-login (more than one device at once)?"; then multi=yes; fi
  grep -qx '/bin/false' /etc/shells || echo '/bin/false' >> /etc/shells
  getent group uvpn >/dev/null || groupadd uvpn
  useradd -M -s /bin/false -G uvpn -e "$expiry" "$user"
  if ! passwd "$user"; then userdel "$user"; err "Password not set; user removed."; return 1; fi
  remember ssh "$user" "$expiry" "$multi"
  ok "User $user created, expires $expiry, multi-login: $multi."
}

delete_ssh_user() {
  local user
  user="$(ask 'Username to delete')"
  valid_name "$user" && id -nG "$user" 2>/dev/null | tr ' ' '\n' | grep -qx uvpn \
    || { err "Not a user created by this installer."; return 1; }
  pkill -u "$user" || true
  userdel "$user"
  forget ssh "$user"
  ok "User $user deleted."
}

list_ssh_users() {
  local u
  getent group uvpn | cut -d: -f4 | tr ',' '\n' | while read -r u; do
    [[ -n "$u" ]] && echo "$u | $(chage -l "$u" | grep '^Account expires')"
  done
  return 0
}
