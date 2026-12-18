#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
# Enter through rootlesskit --net=none or unshare --user --map-root-user --net
# (run_replay_campaign.sh picks one); refuse an existing LAN namespace.
test "$(ip -o link | wc -l)" = 1
ip link set lo up
ip tuntap add dev tap0 mode tap
ip addr add 192.168.1.2/24 dev tap0
ip link set tap0 up
tc qdisc add dev tap0 root tbf rate 98mbit burst 16kb latency 20ms
exec python3 "$(dirname "$(readlink -f "$0")")/capture_replay.py" "$@"
