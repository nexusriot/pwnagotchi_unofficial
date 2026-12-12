# Sharing a Linux laptop's internet with a pwnagotchi over USB

Redo steps 1–3 after every replug or Pi reboot. Nothing needs to be done on the Pi.

Applies to images built from this tree, which manage the USB link with `rpi-usb-gadget`:
before sharing, the Pi is at `10.12.194.1` and your laptop gets a `10.12.194.x` address.
Verified on a Pi Zero 2 W with the 2.9.5.8 image and a laptop running NetworkManager.

## Steps

1. Plug the Pi into its **data** USB port. If it was off, wait about a minute for it to boot.

2. On the laptop, run the sharing script (no arguments):

   ```bash
   sudo ./scripts/linux_connection_share.sh
   ```

   Run it from the repository root. It needs NetworkManager (`nmcli`).
   If it reports several USB network interfaces (a USB ethernet adapter, dock or phone
   tether is also plugged in), pass the Pi's one: `sudo ./scripts/linux_connection_share.sh enx...`.

3. Wait up to a minute, then find the Pi's address:

   ```bash
   ip neigh | grep 10.42.0
   ```

4. Connect, using the address from step 3:

   ```bash
   ssh pi@10.42.0.X
   ```

5. Optional, on the Pi: confirm internet goes through the laptop. The output should say `dev usb0`.

   ```bash
   ip route get 8.8.8.8
   ```

## How it works

- The Pi's `usb0` starts in "shared" mode at `10.12.194.1`, with no internet.
- The script puts the laptop side into NetworkManager "shared" mode (`10.42.0.1`, DHCP and NAT).
- The Pi detects `10.42.0.1`, switches `usb0` to DHCP-client mode and takes a `10.42.0.x` address.
- The USB route (metric 100) wins over the Bluetooth tether (metric 1008) while plugged in. On unplug the Pi falls back to Bluetooth by itself.

## If no 10.42.0.x address appears after two minutes

- Check that sharing is active; this should print a `pwnagotchi-usb` line:

  ```bash
  nmcli -t -f NAME,DEVICE connection show --active | grep pwnagotchi-usb
  ```

- If it prints nothing, run the script again. If that fails, unplug, replug and start from step 2.
- On the Pi, this shows which mode `usb0` is in and why:

  ```bash
  sudo journalctl -u rpi-usb-gadget-ics -n 30 --no-pager
  ```

- Once sharing is on, the laptop can no longer reach the Pi at `10.12.194.1`.

## Why it must be re-run

- The Pi's USB interface name on the laptop (`enx…`) changes on every replug, and the sharing profile is tied to that name.
- The script also adds two Docker forwarding rules when Docker is installed; they are lost when the laptop reboots.

## Other hosts

The Pi also switches to client mode for Windows Internet Connection Sharing (`192.168.137.1`) and macOS Internet Sharing (`192.168.2.1`).
