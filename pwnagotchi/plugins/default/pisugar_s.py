"""
PiSugar S (and S Pro) battery plugin.

The PiSugar S has NO I2C / data link to the Raspberry Pi, so a real battery
percentage can not be read. What the board does give us is one signal:

    JUMPER CONNECTED (the "auto power-on" jumper on the PiSugar S):
        external power present  -> SCL pin (GPIO3, physical pin 5) is LOW
        running on battery      -> SCL pin is HIGH

This plugin reads that level and:

  * shows whether the unit is on external power ("+") or on battery
  * keeps a *time based estimate* of the remaining charge (marked with "~")
  * optionally shuts the Pi down cleanly when the estimate gets low

The estimate is a guess, not a measurement. It drains linearly over
`battery_runtime_minutes` while on battery and refills linearly over
`charge_minutes` while on external power. Tune both values for your setup
(Wi-Fi hopping and Bluetooth tethering make the Pi draw a lot more than idle).

Requirements / caveats:
  * The jumper MUST be connected, otherwise the pin never changes and the
    plugin would think you are always on battery.
  * While external power is present SCL is held low, so I2C devices (other
    battery plugins, I2C displays) will not work at the same time. That is a
    PiSugar S hardware limitation.
  * The pin is only read (via /dev/gpiomem), never configured, so the I2C
    driver keeps owning it.
  * The board cuts power on its own when the cell is empty; the estimate
    based shutdown is only there to give the Pi a chance to sync first.

Configuration (config.toml):

    [main.plugins.pisugar_s]
    enabled = true
    battery_runtime_minutes = 120   # full -> empty while on battery
    charge_minutes = 150            # empty -> full while on external power
    initial_percent = 100           # estimate used the very first time
    show_time_left = false          # also show h:mm left on battery
    lowpower_shutdown = false       # shut down on low estimate (off by default)
    lowpower_shutdown_level = 10    # estimated percent that triggers shutdown
    # advanced
    power_pin = 3                   # BCM pin that carries the signal
    power_present_level = "low"     # "low" for the PiSugar S jumper wiring
    poll_interval = 5               # seconds between pin reads
    state_file = "/etc/pwnagotchi/pisugar_s_state.json"
"""

import json
import logging
import mmap
import os
import struct
import subprocess
import threading
import time

import pwnagotchi
import pwnagotchi.plugins as plugins
import pwnagotchi.ui.fonts as fonts
from pwnagotchi.ui.components import LabeledValue
from pwnagotchi.ui.view import BLACK

GPLEV0 = 0x34  # GPIO pin level register (bank 0), same on BCM2835/2710/2837
MAX_GAP_SECONDS = 600  # a longer pause between reads is not counted as time spent


class PowerPin:
    """Read-only access to a GPIO level that does not change the pin function."""

    def __init__(self, pin):
        self.pin = pin
        self._mem = None
        try:
            fd = os.open('/dev/gpiomem', os.O_RDONLY | os.O_SYNC)
            try:
                self._mem = mmap.mmap(fd, 4096, mmap.MAP_SHARED, mmap.PROT_READ)
            finally:
                os.close(fd)
        except Exception as e:
            logging.warning("[pisugar_s] /dev/gpiomem not usable (%s), falling back to pinctrl", e)

    def level(self):
        """Return 0 or 1, or None if the pin can not be read."""
        if self._mem is not None:
            offset = GPLEV0 + 4 * (self.pin // 32)
            value = struct.unpack_from('<I', self._mem, offset)[0]
            return (value >> (self.pin % 32)) & 1
        try:
            out = subprocess.check_output(['pinctrl', 'lev', str(self.pin)],
                                          stderr=subprocess.DEVNULL, timeout=3)
            return int(out.decode().strip())
        except Exception:
            return None

    def close(self):
        if self._mem is not None:
            self._mem.close()
            self._mem = None


class Estimator:
    """Time based charge estimate. Pure logic, no hardware access."""

    def __init__(self, percent, runtime_minutes, charge_minutes):
        self.percent = max(0.0, min(100.0, float(percent)))
        self.runtime_minutes = max(1.0, float(runtime_minutes))
        self.charge_minutes = max(1.0, float(charge_minutes))

    def advance(self, seconds, powered):
        seconds = max(0.0, min(float(seconds), MAX_GAP_SECONDS))
        if powered:
            self.percent += seconds / 60.0 / self.charge_minutes * 100.0
        else:
            self.percent -= seconds / 60.0 / self.runtime_minutes * 100.0
        self.percent = max(0.0, min(100.0, self.percent))

    def minutes_left(self):
        return self.percent / 100.0 * self.runtime_minutes


class PiSugarS(plugins.Plugin):
    __author__ = 'pwnagotchi-unofficial'
    __version__ = '1.0.0'
    __license__ = 'GPL3'
    __description__ = ('PiSugar S has no I2C: shows external power state and a time based '
                       'battery estimate, with optional safe shutdown.')

    def __init__(self):
        self.options = dict()
        self._pin = None
        self._est = None
        self._powered = None  # None = unknown
        self._pending = None
        self._pending_count = 0
        self._stop = threading.Event()
        self._thread = None
        self._shutdown_started = False
        self._last_save = 0.0

    def _opt(self, key, default):
        return self.options.get(key, default)

    # ---- state persistence -------------------------------------------------
    def _load_percent(self):
        path = self._opt('state_file', '/etc/pwnagotchi/pisugar_s_state.json')
        try:
            with open(path) as f:
                return float(json.load(f)['percent'])
        except Exception:
            return float(self._opt('initial_percent', 100))

    def _save_percent(self, force=False):
        now = time.time()
        if not force and now - self._last_save < 60:
            return
        self._last_save = now
        path = self._opt('state_file', '/etc/pwnagotchi/pisugar_s_state.json')
        try:
            tmp = path + '.tmp'
            with open(tmp, 'w') as f:
                json.dump({'percent': round(self._est.percent, 2)}, f)
            os.replace(tmp, path)
        except Exception as e:
            logging.debug("[pisugar_s] could not save state: %s", e)

    # ---- polling -----------------------------------------------------------
    def _read_powered(self):
        level = self._pin.level()
        if level is None:
            return None
        present_level = 0 if str(self._opt('power_present_level', 'low')).lower() == 'low' else 1
        return level == present_level

    def _debounce(self, reading):
        """Only accept a changed reading after two identical reads in a row."""
        if reading is None:
            return self._powered
        if self._powered is None:
            return reading
        if reading == self._powered:
            self._pending = None
            self._pending_count = 0
            return self._powered
        if reading == self._pending:
            self._pending_count += 1
        else:
            self._pending = reading
            self._pending_count = 1
        if self._pending_count >= 2:
            self._pending = None
            self._pending_count = 0
            return reading
        return self._powered

    def _poll_loop(self):
        interval = max(1.0, float(self._opt('poll_interval', 5)))
        last = time.monotonic()
        while not self._stop.wait(interval):
            now = time.monotonic()
            elapsed = now - last
            last = now
            try:
                new_state = self._debounce(self._read_powered())
                if new_state != self._powered and self._powered is not None:
                    logging.info("[pisugar_s] power source changed: %s",
                                 "external power" if new_state else "battery")
                self._powered = new_state
                if new_state is not None:
                    self._est.advance(elapsed, new_state)
                self._save_percent()
                self._check_shutdown()
            except Exception as e:
                logging.error("[pisugar_s] poll error: %s", e)

    def _check_shutdown(self):
        if not self._opt('lowpower_shutdown', False) or self._shutdown_started:
            return
        if self._powered is False and self._est.percent <= float(self._opt('lowpower_shutdown_level', 10)):
            self._shutdown_started = True
            logging.warning("[pisugar_s] estimated battery %.0f%%, shutting down", self._est.percent)
            self._save_percent(force=True)
            threading.Thread(target=pwnagotchi.shutdown, daemon=True).start()

    # ---- plugin hooks ------------------------------------------------------
    def on_loaded(self):
        pin = int(self._opt('power_pin', 3))
        self._pin = PowerPin(pin)
        self._est = Estimator(self._load_percent(),
                              self._opt('battery_runtime_minutes', 120),
                              self._opt('charge_minutes', 150))
        first = self._read_powered()
        if first is None:
            logging.warning("[pisugar_s] can not read GPIO%d, display will show '?'", pin)
        else:
            self._powered = first
            logging.info("[pisugar_s] started on %s, estimate %.0f%%",
                         "external power" if first else "battery", self._est.percent)
        self._thread = threading.Thread(target=self._poll_loop, daemon=True)
        self._thread.start()

    def on_ui_setup(self, ui):
        ui.add_element('bat', LabeledValue(color=BLACK, label='BAT', value='?',
                                           position=(ui.width() / 2 + 15, 0),
                                           label_font=fonts.Bold, text_font=fonts.Medium))

    def on_unload(self, ui):
        self._stop.set()
        if self._est is not None:
            self._save_percent(force=True)
        if self._pin is not None:
            self._pin.close()
        with ui._lock:
            ui.remove_element('bat')

    def on_ui_update(self, ui):
        if self._powered is None or self._est is None:
            ui.set('bat', '?')
            return
        text = "~%d%%" % round(self._est.percent)
        if self._powered:
            text += '+'
        elif self._opt('show_time_left', False):
            minutes = int(self._est.minutes_left())
            text += " %d:%02d" % (minutes // 60, minutes % 60)
        ui.set('bat', text)
