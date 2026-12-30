# OpenVPN over SSH over WebSocket (sourced, not run directly)
#
# Nothing new listens for this mode. It is built from parts the installer already has:
#
#   app --[HTTP "Upgrade: websocket"]--> uvpn-ws (port 80) --> sshd (22)
#                                                              |  SSH channel "direct-tcpip"
#                                                              v
#                                        OpenVPN tunnel, TCP, 127.0.0.1:1195 (openvpn-server@tunnel)
#
# The SSH login is the same account as add-all / add-ssh. The OpenVPN client certificate is the same one as the
# normal profile (same CA and tls-crypt key); only the transport differs. SSL variant: TLS (stunnel, 443) -> uvpn-ws -> sshd.

SSHWS_FORWARD_HOST=127.0.0.1
SSHWS_FORWARD_PORT=1195

# Port of the SSH WebSocket (uvpn-ws.service: "... ws-proxy.py LISTEN_PORT SSH_PORT")
sshws_port() { awk '/^ExecStart=/{split($0,a," "); print a[3]}' /etc/systemd/system/uvpn-ws.service 2>/dev/null || true; }

# "yes" when sshd lets a normal (tunnel-only) account open forwarding channels
sshws_forwarding() {
  local v user
  local -a match=()
  user="$(getent group uvpn 2>/dev/null | cut -d: -f4 | cut -d, -f1 || true)"
  # Evaluate "Match" blocks for a real tunnel account when there is one
  [[ -z "$user" ]] || match=(-C "user=$user,host=localhost,addr=127.0.0.1")
  v="$(sshd -T "${match[@]}" 2>/dev/null | awk '$1=="allowtcpforwarding"{print $2; exit}' || true)"
  case "${v:-yes}" in yes|all|local) echo yes;; *) echo "$v";; esac
}

# Prints one line per check. Returns 1 if any check failed.
check_ovpn_sshws() {
  local fail=0 wsp sshp reply fwd
  wsp="$(sshws_port)"; sshp="$(ssh_port || echo 22)"
  chk() { # chk "label" command...
    local label="$1"; shift
    if "$@" >/dev/null 2>&1; then printf '  [ OK ] %s\n' "$label"; else printf '  [FAIL] %s\n' "$label"; fail=1; fi
  }
  echo "OpenVPN over SSH WebSocket:"
  chk "SSH server (port $sshp)"                         systemctl is-active --quiet ssh
  chk "SSH WebSocket service (uvpn-ws, port ${wsp:-?})" systemctl is-active --quiet uvpn-ws
  chk "OpenVPN tunnel service (openvpn-server@tunnel)"  systemctl is-active --quiet openvpn-server@tunnel
  chk "OpenVPN tunnel listens on $SSHWS_FORWARD_HOST:$SSHWS_FORWARD_PORT" \
    bash -c "ss -H -lnt 'sport = :$SSHWS_FORWARD_PORT' | grep -q '$SSHWS_FORWARD_HOST:$SSHWS_FORWARD_PORT'"
  fwd="$(sshws_forwarding)"
  if [[ "$fwd" == yes ]]; then
    printf '  [ OK ] sshd allows TCP forwarding\n'
  else
    printf '  [FAIL] sshd has AllowTcpForwarding %s (set it to yes, e.g. in /etc/ssh/sshd_config, then reload ssh)\n' "$fwd"; fail=1
  fi
  if [[ -n "$wsp" ]] && has python3; then
    # The WebSocket door must answer "101" and then hand over the SSH banner.
    reply="$(python3 - "$wsp" <<'PY' 2>/dev/null || true
import socket, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=5)
s.sendall(b"GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
data = b""
try:
    while b"SSH-" not in data and len(data) < 4096:
        chunk = s.recv(1024)
        if not chunk:
            break
        data += chunk
except socket.timeout:
    pass
print("101" if data.startswith(b"HTTP/1.1 101") else "no-101", "banner" if b"SSH-" in data else "no-banner")
PY
)"
    if [[ "$reply" == "101 banner" ]]; then
      printf '  [ OK ] WebSocket upgrade -> 101 -> SSH banner\n'
    else
      printf '  [FAIL] WebSocket upgrade test on port %s (%s)\n' "$wsp" "${reply:-no answer}"; fail=1
    fi
  fi
  if (( fail == 0 )); then
    echo
    echo "  App tweak: HTTP, 'OpenVPN over SSH' on, WebSocket port ${wsp:-80}. Payload (default when empty):"
    echo "    GET / HTTP/1.1[crlf]Host: [host][crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf][crlf]"
    echo "  Login: the SSH username and password of the account. SSL variant: SSL tweak, SSH SSL port (Stunnel)."
  fi
  return "$fail"
}

# Adds whatever is missing, then checks the whole chain.
install_ovpnsshws() {
  [[ -f "$OVPN_DIR/server.conf" ]] || { err "Install OpenVPN first (install.sh)."; return 1; }
  if [[ ! -f /etc/systemd/system/uvpn-ws.service ]]; then
    msg "SSH WebSocket is not installed yet - installing it."
    install_websocket || return 1
  fi
  if [[ ! -f "$OVPN_DIR/tunnel.conf" ]]; then
    msg "OpenVPN tunnel (127.0.0.1:$SSHWS_FORWARD_PORT) is not installed yet - installing it."
    install_ovpntunnel || return 1
  fi
  check_ovpn_sshws
}
