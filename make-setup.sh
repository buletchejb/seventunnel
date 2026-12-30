#!/usr/bin/env bash
# Rebuilds setup.sh (the file list). Run again after ADDING, REMOVING or RENAMING a file in Installer/.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
{
  cat <<'HEAD'
#!/usr/bin/env bash
# SevenTunnel VPS installer: downloads the files below, then runs Installer/install.sh
set -euo pipefail

# >>> CHANGE THIS to your public repository <<<
BASE="${BASE:-https://raw.githubusercontent.com/USERNAME/vps-installer/main}"

FILES=(
HEAD
  find Installer -type f ! -path '*/__pycache__/*' | LC_ALL=C sort | sed 's/^/  /'
  cat <<'TAIL'
)

[[ "$(id -u)" == 0 ]] || { echo "Run as root: sudo ./setup.sh" >&2; exit 1; }
[[ "$BASE" != *USERNAME* ]] || { echo "Edit BASE in setup.sh first (your GitHub username)." >&2; exit 1; }
# a minimal VPS may have neither wget nor curl
if command -v wget >/dev/null 2>&1; then dl() { wget -q -O "$2" "$1"; }
elif command -v curl >/dev/null 2>&1; then dl() { curl -fsSL -o "$2" "$1"; }
else
  apt-get update -qq && apt-get install -y -qq wget >/dev/null
  dl() { wget -q -O "$2" "$1"; }
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
for f in "${FILES[@]}"; do
  echo "Downloading $f"
  mkdir -p "$tmp/$(dirname "$f")"
  dl "$BASE/$f" "$tmp/$f" || { echo "Download failed: $BASE/$f (is the repository public, and is the file uploaded?)" >&2; exit 1; }
done
bash "$tmp/Installer/install.sh" "$@"
TAIL
} > setup.sh
chmod +x setup.sh
echo "setup.sh rebuilt."
