# Pwnagotchi install manual (from this codebase)

Two ways to get a working unit:

- **Path A – flash a prebuilt image** (fastest, recommended).
- **Path B – build the image yourself** from this repo (`make 64bit` / `make 32bit` /
  `make headless`).

| Board | Image | Build target |
|---|---|---|
| Pi Zero 2 W, Pi 3/4/5 | 64-bit (Raspberry Pi kernel 6.18 + nexmon driver via DKMS) | `make 64bit` |
| Pi Zero W | 32-bit | `make 32bit` |
| 64-bit stock test build (cloud-init ssh and `rpi-usb-gadget` enabled) | headless | `make headless` |

---

## Path A – flash a prebuilt image

1. Download the newest `.img.xz` from https://github.com/jayofelony/pwnagotchi/releases
   (pick 64bit for Zero 2 W).
2. Flash it to the SD card (8 GB+, 16 GB recommended) with Raspberry Pi Imager
   ("Use custom") or:
   ```bash
   xzcat pwnagotchi-64bit.img.xz | sudo dd of=/dev/sdX bs=4M status=progress conv=fsync
   ```
   Do NOT use Imager's OS customisation, the image configures itself with cloud-init
   (`stage3/06-patches/files/user-data`).
3. Go to **First boot** below.

## Path B – build the image

### B1. Host requirements
A Debian/Ubuntu x86_64 machine, ~20 GB free, root access.
```bash
sudo apt-get install -y make git quilt qemu-user-static debootstrap zerofree \
  libarchive-tools curl pigz arch-test qemu-utils qemu-system-arm qemu-user \
  gcc-aarch64-linux-gnu gcc-arm-linux-gnueabihf \
  debhelper dh-sequence-dkms dpkg-dev
```
The last three are for the nexmon DKMS package, which every image target builds first.

### B2. Fetch submodules and configure
```bash
make submodules     # bettercap, pwngrid, nexmon, the DKMS packaging tree, pi-gen
```
Edit `config-64bit` (or `config-32bit` / `config-headless`). The Makefile rewrites
`WORK_DIR` and `DEPLOY_DIR` itself (`~/work-64bit`, `~/images`); override with
`make 64bit IMAGE_DIR=/path`. Stages used: pi-gen stage0-2 plus this repo's `stage3`.

### B3. Build
```bash
make 64bit      # Zero 2 W / Pi 3/4/5
make 32bit      # Zero W
```
What happens (Makefile + `stage3/`):
1. `nexmon-dkms` builds the `brcmfmac-nexmon-dkms` package from the submodule and stages it
   in `stage3/03-nexmon/files/`.
2. pi-gen is cloned if missing (`jayofelony/pi-gen`, branch `arm64` for 64-bit) and updated
   with `git pull`.
3. pi-gen runs. The custom stage3 does, in order:
   `00-pre-pwn` (base setup), `01-pwn-packages` (apt packages and the `rpi-usb-gadget`
   package), `02-bettercap-pwngrid`, `03-nexmon` (patched wifi firmware built from source,
   driver via DKMS), `04-install-pwnagotchi` (the Python app into the `/opt/.pwn` venv),
   `05-hcxtools`, `06-patches` (services, launchers, cloud-init user-data, bluetooth
   patch, wifi watchdog), `07-pwnstore`.
4. Image lands in `~/images` as `pwnagotchi-64bit-*.img.xz`.

**The Python package in the image is not this checkout.** `04-install-pwnagotchi` clones
`https://github.com/jayofelony/pwnagotchi.git` inside the image and installs that. The files
under `stage3/` (services, scripts, config) do come from this tree. To run this tree's
Python code, including its Bluetooth fixes and the `pisugar_s` plugin, either change the
clone URL in `stage3/04-install-pwnagotchi/01-run-chroot.sh` before building, or install it
on a running unit:
```bash
rsync -a --exclude .git ./ pi@<pi-address>:/home/pi/pwnagotchi-src/
ssh pi@<pi-address> "cd /home/pi/pwnagotchi-src && sudo /opt/.pwn/bin/pip install --no-deps . && sudo systemctl restart pwnagotchi"
```

Build takes 1-3 hours. If a build breaks, re-run `make 64bit`; to start clean remove
`~/work-64bit`.

### B4. Flash
Same as Path A step 2.

---

## First boot

1. Insert the SD card, connect the Pi **data** USB port (middle port on a Zero) to your
   computer. First boot takes several minutes (cloud-init, key generation, reboots). Wait for it.
2. The Pi shows up as a USB network device (`enx...` in `ip -br a` on your computer). The
   image manages it with `rpi-usb-gadget`: the Pi is at `10.12.194.1` and hands your
   computer a `10.12.194.x` address by DHCP. The old static `10.0.0.2` no longer applies.
3. Log in (user `pi`, password `raspberry`):
   ```bash
   ssh pi@10.12.194.1
   ```
4. **Change the password immediately:** `passwd`. Optionally set your own user in
   `user-data` before first boot (commented example in the file).
5. Web UI: `http://<pi-address>:8080` (login only if `ui.web.auth = true`).
6. To give the Pi internet through your computer, see
   [docs/USB_CONNECTION_SHARE.md](docs/USB_CONNECTION_SHARE.md). The Pi's address changes to
   `10.42.0.x` once sharing is on.

## Configure

All user settings go in `/etc/pwnagotchi/config.toml` (defaults are in
`pwnagotchi/defaults.toml`; never edit the defaults on the device). Minimal example:

```toml
main.name = "mypwny"
main.lang = "en"
main.whitelist = ["MyHomeWiFi", "aa:bb:cc:dd:ee:ff"]   # never attack these

ui.display.enabled = true            # false if you have no screen
ui.display.type = "waveshare_4"      # your display model
ui.display.rotation = 180
ui.web.enabled = true
ui.web.auth = true
ui.web.username = "admin"
ui.web.password = "CHANGE-ME"

personality.deauth = true            # false = passive (more stable bluetooth/wifi)
personality.associate = true

main.plugins.grid.enabled = true
main.plugins.webcfg.enabled = true
```
Apply: `sudo systemctl restart pwnagotchi` (or `pwnagotchi` mode switch, see below).

## Modes

`pwnlib` decides at boot (`stage3/06-patches/files/pwnlib`, `is_auto_mode`):
- USB network `usb0` up at boot -> **MANU** (manual: web UI, ssh, no attacks).
- No USB link -> **AUTO** (battery operation, attacks + handshake capture).
- Force: `sudo touch /root/.pwnagotchi-auto` (or `-manual`) then `sudo reboot`; the file is
  consumed once.
Handshakes are saved to `/etc/pwnagotchi/handshakes`.

## Optional: phone Bluetooth tether (internet for the Pi)

1. Phone: enable Bluetooth, make it visible, enable **Bluetooth tethering** (Android) /
   Personal Hotspot (iOS).
2. Enable the plugin and restart pwnagotchi:
   ```toml
   [main.plugins.bt-tether]
   enabled = true
   watchdog_dry_run = false   # let the watchdog reset Bluetooth when the link goes dead
   ```
3. Open `http://<pi-address>:8080/plugins/bt-tether`, press **Scan**, then **Pair** next to
   your phone and confirm the passkey on the phone. The plugin trusts the phone, connects,
   requests DHCP on `bnep0`, and remembers the phone's MAC.
4. All options with their defaults are in `defaults.toml` under `[main.plugins.bt-tether]`.
   The pre-2.9.5.7 plugin's `phone-name`, `phone`, `ip`, `gateway` and `dns` keys are ignored.

Known issue on Zero 2 W: the Bluetooth controller can stop responding (`bnep0 ... transmit
queue 0 timed out`, then `hci0: command ... tx timeout` in `dmesg`). On the test unit every
hang followed a large download over the tether; that link is a correlation, not proven.
- With `watchdog_dry_run = false` the plugin recovers by itself in about 3 minutes: it
  restarts Bluetooth, and when the controller still does not answer it reloads `hci_uart`.
- Avoid bulk downloads over the tether. Two updaters can download by themselves; turn both
  off when Bluetooth is the Pi's only internet:
  - the `auto-update` plugin: `main.plugins.auto-update.enabled = false`;
  - the systemd timer: `sudo systemctl disable --now auto-update.timer`. In this tree it
    only downloads when upstream publishes a release newer than the installed version (the
    2.9.5.8 image's timer cloned the whole repository 5 minutes after every boot).
- Both updaters install **upstream** releases (`jayofelony/pwnagotchi`). Once upstream
  publishes a version above the one installed, they replace this tree's code with it.

## Optional: battery plugins

- PiSugar 2/3 (I2C): `main.plugins.pisugarx.enabled = true`.
- PiSugar S (no I2C): `main.plugins.pisugar_s.enabled = true` (this fork,
  `pwnagotchi/plugins/default/pisugar_s.py`; needs the jumper connected; shows power state
  and a time-based estimate only).
- Custom plugins: put `.py` files in `/usr/local/share/pwnagotchi/custom-plugins/` and enable
  them in `config.toml`.

## Update / backup

- Backup: `/etc/pwnagotchi/config.toml`, `/etc/pwnagotchi/handshakes/`,
  `/etc/pwnagotchi/id_rsa*` (pwngrid identity, private), custom plugins,
  `/etc/NetworkManager/system-connections/` (phone profile). `auto_backup` plugin can do it.
- Update: flash the new image and restore the files above (simplest), or enable the
  `auto-update` plugin (not over a Bluetooth tether, see above).

## Troubleshooting

| Symptom | Check |
|---|---|
| Can't ssh | USB data port? `ip -br a` for the new `enx...` interface and its address; see First boot step 2. After internet sharing is on, the Pi is at `10.42.0.x` (`ip neigh \| grep 10.42.0`) |
| No wifi / `Set Channel failed -110` | `sudo systemctl restart bettercap pwnagotchi`; reboot; `fix_services` plugin reloads `brcmfmac` |
| Bluetooth `hci0 ... tx timeout` | `sudo modprobe -r hci_uart && sudo modprobe hci_uart && sudo systemctl restart bluetooth` (a plain `systemctl restart bluetooth` does not clear it); see the Bluetooth tether section |
| Logs | `journalctl -u pwnagotchi -u bettercap -f`, `/etc/pwnagotchi/log/pwnagotchi.log` |
| Service status | `systemctl status pwnagotchi bettercap pwngrid-peer` |
