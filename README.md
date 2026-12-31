# SevenTunnel VPS Installer

Installs and manages SSH, SSH-WS, Dropbear, Stunnel, OpenVPN (+ WS / SSL / tunnel), Xray (VLESS REALITY / WS), Trojan,
Shadowsocks, WireGuard, Hysteria2, ZIVPN, SlowDNS (dnstt) and Squid on a fresh Debian / Ubuntu VPS.

## Install (as root)

```
wget -O setup.sh https://raw.githubusercontent.com/buletchejb/seventunnel/main/setup.sh && chmod +x setup.sh && ./setup.sh
```
,,,,,,
uninstall


wget -O uninstall.sh https://raw.githubusercontent.com/buletchejb/seventunnel/main/uninstall.sh && chmod +x uninstall.sh && ./uninstall.sh
,,,,,,,,,

Not root? Put `sudo` before `./setup.sh`.
With SlowDNS: `DNSTT_DOMAIN=ns.example.com ./setup.sh`

After the install, type `menu`.

## Files

| Path | What |
|---|---|
| `setup.sh` | Downloads every file of `Installer/` and runs `Installer/install.sh`. Generated, do not edit by hand (except `BASE`). |
| `make-setup.sh` | Rebuilds `setup.sh`. Run `bash make-setup.sh` after you ADD, REMOVE or RENAME a file in `Installer/`, then commit both. |
| `Installer/lib/cert.vars` | Details written into the OpenVPN certificates (country, city, organization, email). Edit once. |
| `Installer/` | The installer itself (`install.sh`, `modules/`, `commands/`, `lib/`). |

This repository must stay PUBLIC (the VPS downloads the files without a login) and must contain only the Installer: no keys, tokens or passwords.
