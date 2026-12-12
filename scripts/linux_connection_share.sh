#!/usr/bin/env bash
set -e

# Share this computer's internet connection with a pwnagotchi plugged in over
# USB.
#
# The image's rpi-usb-gadget package does NOT use a fixed 10.0.0.2 address any
# more. By default the unit runs usb0 in "shared" mode (unit = 10.12.194.1,
# hands this computer a DHCP lease, no internet for the unit). Its ics-watch
# service only switches usb0 to DHCP-client mode - which is what gives the unit
# internet - once it sees a known connection-sharing gateway answer on the
# link: 10.42.0.1 (NetworkManager "shared"), 192.168.137.1 (Windows ICS) or
# 192.168.2.1 (macOS Internet Sharing). A hand-assigned 10.0.0.1 with a NAT
# rule, as this script used to set up, is never detected.
#
# So: put the host side of the link into NetworkManager's "shared" mode, which
# gives it 10.42.0.1 and runs DHCP + NAT for the unit.
#
# usage: sudo ./linux_connection_share.sh [usb-interface]

CON_NAME="pwnagotchi-usb"

if [ "$(id -u)" -ne 0 ]; then
  echo "run this script as root (sudo)" >&2
  exit 1
fi

if ! command -v nmcli >/dev/null 2>&1; then
  echo "nmcli not found. Without NetworkManager, give the USB interface the" >&2
  echo "address 10.42.0.1/24 and run a DHCP server + NAT on it yourself." >&2
  exit 1
fi

# find the gadget interface by its USB ethernet driver unless one was given.
# USB ethernet adapters, docks and phone tethers use the same drivers, so with
# more than one candidate refuse to guess: sharing onto the wrong one would
# take over that adapter.
USB_IFACE=${1:-}
if [ -z "$USB_IFACE" ]; then
  candidates=()
  for dev in /sys/class/net/*; do
    drv="$(basename "$(readlink -f "$dev/device/driver" 2>/dev/null)" 2>/dev/null)"
    case "$drv" in
      cdc_ether|rndis_host|cdc_ncm|cdc_eem|cdc_subset)
        candidates+=("$(basename "$dev")")
        ;;
    esac
  done
  if [ "${#candidates[@]}" -gt 1 ]; then
    echo "several USB network interfaces found: ${candidates[*]}" >&2
    echo "pass the unit's one explicitly: $0 <usb-interface>" >&2
    exit 1
  fi
  USB_IFACE="${candidates[0]:-}"
fi

if [ -z "$USB_IFACE" ] || [ ! -e "/sys/class/net/$USB_IFACE" ]; then
  echo "USB gadget interface not found - is the unit plugged into its data port?" >&2
  echo "usage: $0 [usb-interface]   (see 'ip link' for the name, e.g. enx...)" >&2
  exit 1
fi

echo "Sharing internet with the unit on $USB_IFACE"

nmcli connection delete "$CON_NAME" >/dev/null 2>&1 || true
nmcli connection add type ethernet ifname "$USB_IFACE" con-name "$CON_NAME" \
  ipv4.method shared ipv6.method disabled connection.autoconnect yes >/dev/null
nmcli connection up "$CON_NAME" >/dev/null

# Docker sets the FORWARD policy to DROP, which silently blocks the shared
# traffic. DOCKER-USER only exists when Docker is installed.
if command -v iptables >/dev/null 2>&1 && iptables -nL DOCKER-USER >/dev/null 2>&1; then
  iptables -C DOCKER-USER -i "$USB_IFACE" -j ACCEPT 2>/dev/null ||
    iptables -I DOCKER-USER -i "$USB_IFACE" -j ACCEPT
  iptables -C DOCKER-USER -o "$USB_IFACE" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null ||
    iptables -I DOCKER-USER -o "$USB_IFACE" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
fi

echo "Done. The unit switches to client mode within about a minute and gets a"
echo "10.42.0.x address. Find it with:  ip neigh show dev $USB_IFACE"
