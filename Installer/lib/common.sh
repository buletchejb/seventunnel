# Shared settings and functions (sourced, not run directly)
VERSION="1.1.0"
APP_DIR="/etc/universal-vpn"
BASE_DIR="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")"
CLIENT_DIR="/root/vpn-clients"
LOG_FILE="/var/log/universal-vpn-installer.log"
OVPN_DIR="/etc/openvpn/server"
RSA_DIR="/etc/openvpn/easy-rsa"
HY2_DIR="/etc/hysteria"
XRAY_CONF="/usr/local/etc/xray/config.json"
OVPN_NET="10.8.0.0/24"
DNS_TUN_IP="10.53.53.1"
DNS_TUN_NET="10.53.53.0/24"
OS_ID=""
OS_VERSION=""
ARCH=""
SERVER_IP="${SERVER_IP:-}"
AUTO="${AUTO:-0}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'

log()  { echo "$(date '+%F %T') $*" >>"$LOG_FILE" 2>/dev/null || true; }
msg()  { echo -e "${BLUE}[INFO]${NC} $*"; log "INFO $*"; }
ok()   { echo -e "${GREEN}[ OK ]${NC} $*"; log "OK $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; log "WARN $*"; }
err()  { echo -e "${RED}[ERR ]${NC} $*" >&2; log "ERR $*"; }
pause(){ read -r -p "Press Enter to continue..." _ || true; }
need_root(){ [[ "${EUID}" -eq 0 ]] || { echo "Run this installer as root." >&2; exit 1; }; }
has(){ command -v "$1" >/dev/null 2>&1; }
ask(){ local prompt="$1" default="${2:-}" value; if [[ "$AUTO" == 1 ]]; then echo "$default"; return 0; fi; read -r -p "$prompt${default:+ [$default]}: " value; echo "${value:-$default}"; }
confirm(){ local yn; [[ "$AUTO" == 1 ]] && return 1; read -r -p "$1 [y/N]: " yn; [[ "$yn" =~ ^[Yy]$ ]]; }
valid_port(){ [[ "$1" =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 )); }
valid_name(){ [[ "$1" =~ ^[a-z][a-z0-9_-]{0,30}$ ]]; }

on_err(){
  local rc=$?
  err "FAILED (exit $rc) in ${BASH_SOURCE[1]:-?} line $1, function ${FUNCNAME[1]:-main}"
  err "Command: $2"
}

detect_os() {
  [[ -r /etc/os-release ]] || { err "Cannot identify Linux distribution."; exit 1; }
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID="${ID:-unknown}"
  OS_VERSION="${VERSION_ID:-unknown}"
  ARCH="$(dpkg --print-architecture 2>/dev/null || uname -m)"
  case "$OS_ID" in ubuntu|debian) ;; *) err "Supported systems: Ubuntu and Debian. Detected: $OS_ID"; exit 1;; esac
  case "$OS_ID:$OS_VERSION" in
    ubuntu:22.04|ubuntu:24.04|debian:11|debian:12|debian:13) ;;
    *) warn "Untested release $OS_ID $OS_VERSION. Continuing at your own risk." ;;
  esac
}

apt_install() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y "$@"
}

setup_base() {
  mkdir -p "$APP_DIR" "$CLIENT_DIR"
  chmod 700 "$CLIENT_DIR"
  touch "$LOG_FILE"
  chmod 600 "$LOG_FILE"
  msg "Installing common tools..."
  apt_install ca-certificates curl openssl iproute2 iptables jq
  ok "Base packages installed."
}

public_ip() {
  local ip
  ip="$(curl -4fsS --max-time 5 https://api.ipify.org 2>/dev/null || true)"
  echo "${ip:-YOUR_SERVER_IP}"
}

wan_if()  { ip -4 route show default | awk '!d{for(i=1;i<NF;i++) if($i=="dev") d=$(i+1)} END{print d}'; }
local_ip(){ ip -4 route get 1.1.1.1 | awk '!s{for(i=1;i<NF;i++) if($i=="src") s=$(i+1)} END{print s}'; }

# Open a port in UFW only when UFW is active. Cloud firewalls must be opened separately.
allow_port() {
  if has ufw && ufw status | grep -q '^Status: active'; then
    ufw allow "$1/$2"
  fi
  warn "Make sure $1/$2 is also open in your VPS provider firewall."
}

port_free() {
  local port="$1" proto="$2" owner="$3" flag="-lnt" used
  [[ "$proto" == udp ]] && flag="-lnu"
  used="$(ss -H -p "$flag" "sport = :$port")"
  if [[ -n "$used" && "$used" != *"\"$owner"* ]]; then
    warn "Port $port/$proto is already in use."
    confirm "Continue anyway (only if it is this same service)?"
  fi
}

# NAT + forwarding for a VPN subnet, restored at boot by a systemd unit.
enable_nat() {
  local subnet="$1" tag
  tag="${subnet//[.\/]/-}"
  [[ -n "$(wan_if)" ]] || { err "No default network interface found."; return 1; }
  echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/99-universal-vpn.conf
  sysctl -w net.ipv4.ip_forward=1 >/dev/null
  cat > /usr/local/sbin/uvpn-nat <<'EOF'
#!/bin/sh
# usage: uvpn-nat SUBNET
set -e
IF=$(ip -4 route show default | awk '!d{for(i=1;i<NF;i++) if($i=="dev") d=$(i+1)} END{print d}')
iptables -t nat -C POSTROUTING -s "$1" -o "$IF" -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -s "$1" -o "$IF" -j MASQUERADE
iptables -C FORWARD -s "$1" -j ACCEPT 2>/dev/null || iptables -I FORWARD -s "$1" -j ACCEPT
iptables -C FORWARD -d "$1" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || iptables -I FORWARD -d "$1" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
EOF
  chmod 755 /usr/local/sbin/uvpn-nat
  cat > "/etc/systemd/system/uvpn-nat-$tag.service" <<EOF
[Unit]
Description=NAT for $subnet
After=network-online.target ufw.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/uvpn-nat $subnet
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable "uvpn-nat-$tag.service"
  systemctl restart "uvpn-nat-$tag.service"
  ok "NAT enabled for $subnet."
}

service_state() {
  if systemctl is-active --quiet "$1"; then echo "ACTIVE"; else echo "INACTIVE"; fi
}

ssh_port() { sshd -T 2>/dev/null | awk '$1=="port" && !p{p=$2} END{print p ? p : 22}'; }

run() {
  local rc had_e=0
  [[ $- == *e* ]] && had_e=1
  trap - ERR
  set +e
  ( set -Ee; trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR; "$@" )
  rc=$?
  (( had_e )) && set -e
  (( rc == 0 )) || err "Action did not complete (exit $rc)."
  return "$rc"
}

# Shared start-up for the management commands.
init_command() {
  need_root
  [[ -r "$APP_DIR/server_ip" ]] || { err "Run install.sh first."; exit 1; }
  SERVER_IP="$(cat "$APP_DIR/server_ip")"
  trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR
}

# ---- account registry: "type name expiry multi" per line ----
ask_expiry() {
  local v n base="${1:-$(date +%F)}"
  v="$(ask 'Validity: days (7 or 7d) or months (1m)' '30d')"
  [[ "$v" =~ ^([1-9][0-9]{0,2})([dm]?)$ ]] || { err "Use e.g. 7d or 2m."; return 1; }
  n="${BASH_REMATCH[1]}"
  if [[ "${BASH_REMATCH[2]}" == m ]]; then date -d "$base $n months" +%F; else date -d "$base $n days" +%F; fi
}
forget() {
  [[ -f "$APP_DIR/accounts" ]] || return 0
  sed -i "/^$1 $2 /d" "$APP_DIR/accounts"
}
remember() {
  forget "$1" "$2"
  echo "$1 $2 $3 ${4:--}" >> "$APP_DIR/accounts"
}

# ---- stunnel sections (TLS wrappers) ----
# stunnel_accept NAME : port of section [NAME] (empty when absent)
stunnel_accept() { awk -v s="[$1]" '$0==s{f=1;next} /^\[/{f=0} f && $1=="accept"{print $3; exit}' /etc/stunnel/stunnel.conf 2>/dev/null || true; }
# stunnel_set NAME ACCEPT_PORT LOCAL_PORT : (re)write only our own section
stunnel_set() {
  local conf=/etc/stunnel/stunnel.conf
  awk -v s="[$1]" '/^\[/{skip=($0==s)} !skip' "$conf" > "$conf.new" && cat "$conf.new" > "$conf"
  rm -f "$conf.new"
  printf '[%s]\naccept = %s\nconnect = 127.0.0.1:%s\ncert = /etc/stunnel/stunnel.pem\n' "$1" "$2" "$3" >> "$conf"
}
