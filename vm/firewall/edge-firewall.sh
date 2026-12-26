#!/bin/sh
# Internet-only access for the containers on the `edge` network (cloudflared and
# the public Immich proxies): they can talk to each other and to the internet, but
# not to the LAN, Tailscale, this VM or ports published on it.
# Rules match the bridge name set in docker-compose.yaml, so they survive redeploys.
# Safe to run again. "edge-firewall.sh remove" undoes everything.
set -eu

BRIDGE=br-edge
PRIVATE="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16"
ipt() { iptables -w 10 "$@"; }

# Docker creates DOCKER-USER; create it if this runs first.
ipt -N DOCKER-USER 2>/dev/null || true

while ipt -D DOCKER-USER -i "$BRIDGE" -j EDGE-FORWARD 2>/dev/null; do :; done
while ipt -D INPUT -i "$BRIDGE" -j EDGE-INPUT 2>/dev/null; do :; done
for chain in EDGE-FORWARD EDGE-INPUT; do
  ipt -F "$chain" 2>/dev/null || true
  ipt -X "$chain" 2>/dev/null || true
done
[ "${1:-}" = remove ] && exit 0

# Routed traffic: the LAN, the NAS and other Docker networks.
ipt -N EDGE-FORWARD
ipt -A EDGE-FORWARD -o "$BRIDGE" -j RETURN
ipt -A EDGE-FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
for net in $PRIVATE; do ipt -A EDGE-FORWARD -d "$net" -j DROP; done
ipt -A EDGE-FORWARD -j RETURN

# Traffic to the VM itself: SSH, Portainer and published ports.
ipt -N EDGE-INPUT
ipt -A EDGE-INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
ipt -A EDGE-INPUT -j DROP

ipt -I DOCKER-USER 1 -i "$BRIDGE" -j EDGE-FORWARD
ipt -I INPUT 1 -i "$BRIDGE" -j EDGE-INPUT
