#!/usr/bin/env bash
# SevenTunnel VPS installer loader.
# The real installer is shipped encrypted; this file only downloads,
# checks and decrypts it (key asked at install time), then hands off to Installer/install.sh.
set -euo pipefail
BASE="${BASE:-https://raw.githubusercontent.com/buletchejb/seventunnel/main}"
# The key is NOT stored in this public file: pass it as INSTALLER_KEY=... or type it when asked.
KEY="${INSTALLER_KEY:-}"
if [[ -z "$KEY" ]]; then
  if [[ -r /dev/tty ]]; then read -rsp "Installer key: " KEY </dev/tty; echo
  else echo "Set INSTALLER_KEY first:  sudo INSTALLER_KEY=yourkey ./setup.sh" >&2; exit 1; fi
fi
[[ -n "$KEY" ]] || { echo "No installer key given." >&2; exit 1; }

[[ "$(id -u)" == 0 ]] || { echo "Run as root: sudo ./setup.sh" >&2; exit 1; }
command -v openssl >/dev/null 2>&1 || { apt-get update -qq && apt-get install -y -qq openssl >/dev/null; }
if command -v wget >/dev/null 2>&1; then dl() { wget -q -O "$2" "$1"; }
elif command -v curl >/dev/null 2>&1; then dl() { curl -fsSL -o "$2" "$1"; }
else apt-get update -qq && apt-get install -y -qq curl >/dev/null; dl() { curl -fsSL -o "$2" "$1"; }
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
dl "$BASE/installer.tar.gz.enc" "$tmp/installer.tar.gz.enc" || { echo "Download failed: $BASE/installer.tar.gz.enc" >&2; exit 1; }
dl "$BASE/installer.tar.gz.enc.sha256" "$tmp/installer.tar.gz.enc.sha256" 2>/dev/null || true
if [[ -s "$tmp/installer.tar.gz.enc.sha256" ]]; then
  echo "$(cat "$tmp/installer.tar.gz.enc.sha256")  $tmp/installer.tar.gz.enc" | sha256sum -c -     || { echo "Checksum mismatch: download is corrupted or tampered with." >&2; exit 1; }
fi
openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -k "$KEY"   -in "$tmp/installer.tar.gz.enc" -out "$tmp/installer.tar.gz"   || { echo "Could not decrypt the installer (wrong key, or a corrupted download)." >&2; exit 1; }
tar -xzf "$tmp/installer.tar.gz" -C "$tmp"
bash "$tmp/Installer/install.sh" "$@"
