#!/usr/bin/env bash
# Generic conditional IPv6 neighbour-discovery workaround. Linux + iproute2 + iputils + Python 3.
set -u
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin
UNIT=zyxel-ipv6-fix
DEST=/usr/local/sbin/$UNIT
MODE=${1:-local}
log(){ printf '%s\n' "$*"; }
usage() { log "Usage: bash $0 [--check|--install|--uninstall]"; exit 2; }
(( $# <= 1 )) || usage
case "$MODE" in
 local|--check|--run) ;;
 --install)
  (( EUID == 0 )) || { log 'Run with sudo to install.'; exit 1; }
  command -v systemctl >/dev/null && [[ -d /run/systemd/system ]] || { log 'Systemd is unavailable.'; exit 2; };;
 --uninstall)
  (( EUID == 0 )) || { log 'Run with sudo to uninstall.'; exit 1; }
  if [[ -f /etc/systemd/system/$UNIT.timer ]]; then
   systemctl disable --now "$UNIT.timer" || exit 1
  fi
  if [[ -f /etc/systemd/system/$UNIT.service ]]; then
   systemctl stop "$UNIT.service" || exit 1
  fi
  rm -f "/etc/systemd/system/$UNIT.service" "/etc/systemd/system/$UNIT.timer" "$DEST" || exit 1
  systemctl daemon-reload
  exit $?;;
 *) usage;;
esac
for cmd in ip ping python3; do command -v "$cmd" >/dev/null || { log "Missing dependency: $cmd"; exit 2; }; done

# Derive candidate router LAN addresses from the actual default route and on-link /64.
# This is a hypothesis, not a universal IPv6 convention: router must use same IID.
if ! pairs=$(python3 - "$MODE" <<'PY'
import json, subprocess, ipaddress, pathlib, sys

def ip(*args):
    p=subprocess.run(['ip','-j','-6',*args],capture_output=True,text=True)
    if p.returncode: return []
    return json.loads(p.stdout)
local_only = sys.argv[1] == 'local'
targets = ('2001:db8::1',) if local_only else ('2606:4700:4700::1111', '2001:4860:4860::8888')
for target in targets:
    routes=ip('route','get',target)
    if routes: break
if not routes: sys.exit(0)
r=routes[0]; dev=r.get('dev'); gw=r.get('gateway')
if not dev or not gw: sys.exit(0)
try:
    if pathlib.Path('/proc/sys/net/ipv6/conf',dev,'disable_ipv6').read_text().strip() != '0': sys.exit(0)
    gateway=ipaddress.IPv6Address(gw.split('%')[0])
except (OSError,ValueError): sys.exit(0)
if not gateway.is_link_local: sys.exit(0)
if local_only:
    print(dev, gateway)
    sys.exit(0)
# Only infer router address for a real MAC-derived EUI-64 gateway.
if gateway.packed[11:13] != b'\xff\xfe': sys.exit(0)
for link in ip('addr','show','dev',dev,'scope','global'):
    for a in link.get('addr_info',[]):
        if a.get('family')!='inet6' or a.get('prefixlen')!=64: continue
        if a.get('preferred_life_time') in (0,'0') or any(a.get(k) for k in ('tentative','dadfailed','deprecated')): continue
        if set(a.get('flags',[])) & {'tentative','dadfailed','deprecated'}: continue
        src=ipaddress.IPv6Address(a['local'])
        if src not in ipaddress.IPv6Network('2000::/3'): continue
        router=ipaddress.IPv6Address((int(src)>>64<<64)|(int(gateway)&((1<<64)-1)))
        if router == src: continue
        candidate_routes = ip('route', 'get', str(router), 'from', str(src))
        if candidate_routes and candidate_routes[0].get('dev') == dev and not candidate_routes[0].get('gateway'):
            print(dev, src, router)
PY
); then log 'Could not inspect IPv6 configuration.'; exit 2; fi
if [[ "$MODE" == local ]]; then
 if [[ -z "$pairs" ]]; then log 'No usable link-local IPv6 gateway; skipping.'; exit 0; fi
 read -r dev gateway <<< "$pairs"
 if ping -6 -n -I "$dev" -c 3 -W 2 "$gateway" >/dev/null 2>&1; then
  log 'Local IPv6 gateway replied.'
  exit 0
 fi
 log 'Local IPv6 gateway did not reply to ping.'
 exit 1
fi
if [[ -z "$pairs" ]]; then log 'Skipped: no eligible enabled IPv6 interface, global /64 address or EUI-64 gateway. Nothing installed.'; exit 0; fi
probe(){ ping -6 -n -I "$1" -c 1 -W 2 2606:4700:4700::1111 >/dev/null 2>&1 || ping -6 -n -I "$1" -c 1 -W 2 2001:4860:4860::8888 >/dev/null 2>&1; }
confirmed=0; failed=0
while read -r dev src router; do
 if probe "$src"; then log "Internet IPv6 probe succeeded; no repair needed."; continue; fi
 # Repeat baseline to reduce false positives from transient loss.
 if probe "$src"; then log "Internet IPv6 probe succeeded on retry."; continue; fi
 log "Internet IPv6 probes failed; trying the on-link router candidate."
 # Require router response AND restored Internet ping before considering installation.
 if ping -6 -n -I "$src" -I "$dev" -c 2 -W 2 "$router" >/dev/null 2>&1 && probe "$src"; then
  log "Internet IPv6 probe succeeded after the workaround."; confirmed=1
 else
  log "Recovery could not be verified."; failed=1
 fi
done <<< "$pairs"
if [[ "$MODE" == --check || "$MODE" == --run ]]; then exit "$failed"; fi
if (( ! confirmed )); then log 'No verified repair; nothing installed or changed persistently.'; exit "$failed"; fi
install -m 755 -- "$(readlink -f "$0")" "$DEST" || exit 2
cat > "/etc/systemd/system/$UNIT.service" <<'SERVICE' || exit 2
[Unit]
Description=Check IPv6 and repair router neighbour discovery when needed
After=network.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/zyxel-ipv6-fix --run
TimeoutStartSec=180
SERVICE
cat > "/etc/systemd/system/$UNIT.timer" <<'TIMER' || exit 2
[Unit]
Description=Periodic conditional IPv6 connectivity check
[Timer]
OnBootSec=30s
OnUnitInactiveSec=60s
AccuracySec=5s
[Install]
WantedBy=timers.target
TIMER
systemctl daemon-reload && systemctl enable --now "$UNIT.timer" || { log 'Timer installation failed; use --uninstall to clean up.'; exit 2; }
log 'Verified workaround; periodic check installed.'
exit "$failed"
