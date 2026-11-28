"""One module's I/O, its control parameters and its relay timing."""

import json
import re
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

API_400 = "400"
API_NUMBERED = "numbered"
API_ORIGINAL = "original"

XML_DECL = '<?xml version="1.0" encoding="utf-8" ?>\n'

# Relay modes 3 (pulse if off) and 7 (off after pulse) arrived in 400 Series firmware 3.13.7.8.
SPECIAL_PULSE_FIRMWARE = (3, 13, 7, 8)


def firmware_tuple(text):
    return tuple(int(p) for p in re.findall(r"\d+", str(text)))


def number(text):
    try:
        return float(text)
    except (TypeError, ValueError):
        return None


def fmt_seconds(value):
    return f"{value:g}"


class RealClock:
    def monotonic(self):
        return time.monotonic()

    def wall(self):
        return time.time()


class FakeClock:
    """A clock tests move by hand."""

    def __init__(self, wall=1795800000.0):
        self.t = 0.0
        self.base = wall

    def advance(self, seconds):
        self.t += seconds

    def monotonic(self):
        return self.t

    def wall(self):
        return self.base + self.t


class Relay:
    def __init__(self, duration):
        self.duration = duration
        self.pulse_end = None
        self.off_after_pulse = False
        self.pending = None  # a pulse time sent after the command or alone waits for the next pulse


class Device:
    def __init__(self, profile, clock=None, on_change=None):
        self.profile = profile
        self.clock = clock or RealClock()
        self.on_change = on_change or (lambda: None)
        self.api = profile.get("api", API_400)
        self.model = profile.get("model", "")
        self.firmware = str(profile.get("firmware", ""))
        self.serial = profile.get("serial", "00:0C:C8:00:00:00")
        self.names = dict(profile.get("names", {}))
        self.units = dict(profile.get("units", {}))
        self.values = {}
        self.order = []
        for tag, value in profile.get("io", []):
            self.order.append(tag)
            self.values[tag] = value
        self.diagnostics = dict(profile.get("diagnostics", {}))
        duration = float(profile.get("pulse_duration", 1.0))
        self.relays = {tag: Relay(duration) for tag in self.order if self.relay_index(tag)}
        self.changes = 0

    # ---- I/O names --------------------------------------------------------------------------

    def relay_index(self, tag):
        """The relay number a state tag names, or None."""
        if self.api == API_400:
            m = re.fullmatch(r"relay(\d+)", tag)
        elif self.api == API_NUMBERED:
            m = re.fullmatch(r"relay(\d+)state", tag)
        else:
            return "1" if tag == "relaystate" else None
        return m.group(1) if m else None

    def relay_tag(self, index):
        if self.api == API_400:
            return f"relay{index}"
        if self.api == API_NUMBERED:
            return f"relay{index}state"
        return "relaystate"

    def custom_tag(self, tag):
        return self.names.get(tag, tag)

    def from_custom(self, name):
        for tag, custom in self.names.items():
            if custom == name:
                return tag
        return name

    # ---- time -------------------------------------------------------------------------------

    def tick(self):
        """End pulses that are due."""
        now = self.clock.monotonic()
        for tag, relay in self.relays.items():
            if relay.pulse_end is not None and now >= relay.pulse_end:
                relay.pulse_end = None
                relay.off_after_pulse = False
                self.set_value(tag, "0")

    def set_value(self, tag, value):
        if self.values.get(tag) != value:
            self.values[tag] = value
            self.changes += 1
            self.on_change()

    def value(self, tag):
        value = self.values.get(tag)
        if value is None and tag in ("utcTime", "time"):
            return str(int(self.clock.wall()))
        return "" if value is None else str(value)

    # ---- reads ------------------------------------------------------------------------------

    def state_items(self, custom=False, units=False, json_extra=False):
        self.tick()
        items = []
        for tag in self.order:
            value = self.value(tag)
            if units and tag in self.units and value != "x.x":
                value = f"{value} {self.units[tag]}"
            items.append((self.custom_tag(tag) if custom else tag, value))
        if self.api == API_400:
            items.append(("serialNumber", self.serial))
            if json_extra and "min_rec_refresh" in self.profile:
                items.append(("minRecRefresh", str(self.profile["min_rec_refresh"])))
        return items

    def diagnostics_items(self, json_extra=False):
        self.tick()
        if self.api == API_400:
            items = [
                ("modelNumber", self.model),
                ("firmwareRevision", self.firmware),
                ("serialNumber", self.serial),
                ("vin", self.value("vin")),
            ]
            # Measured: diagnostics.json carries minRecRefresh, diagnostics.xml does not.
            if json_extra and "min_rec_refresh" in self.profile:
                items.append(("minRecRefresh", str(self.profile["min_rec_refresh"])))
            items += [
                ("utcTime", self.value("utcTime")),
                ("timezoneOffset", self.value("timezoneOffset")),
            ]
            return items
        return [(k, str(v)) for k, v in self.diagnostics.items()]

    def has_diagnostics(self):
        if self.api == API_400:
            return True
        return bool(self.diagnostics) and self.profile.get("diagnostics_xml", True)

    def has_custom_state(self):
        return self.api == API_400

    # ---- writes -----------------------------------------------------------------------------

    def apply(self, params, custom=False):
        """Run a query's parameters in order. Unknown or read-only parameters are ignored."""
        self.tick()
        if self.api == API_400:
            self._apply_400(params, custom)
        elif self.api == API_NUMBERED:
            self._apply_numbered(params)
        else:
            self._apply_original(params)

    def _apply_400(self, params, custom):
        before = {}  # pulse times sent ahead of their relay's command apply to it
        commanded = set()
        for key, raw in params:
            tag = self.from_custom(key) if custom else key
            m = re.fullmatch(r"pulseTime(\d+)", key)
            if m:
                seconds = number(raw)
                if seconds is None:
                    continue
                index = m.group(1)
                if index in commanded:
                    relay = self.relays.get(self.relay_tag(index))
                    if relay:
                        relay.pending = seconds
                else:
                    before[index] = seconds
                continue
            m = re.fullmatch(r"relay(\d+)(State)?", tag)
            if m and self.relay_tag(m.group(1)) in self.relays:
                index = m.group(1)
                commanded.add(index)
                self._relay_command(index, raw, before.pop(index, None))
                continue
            m = re.fullmatch(r"digitalIO(\d+)", tag)
            if m and tag in self.values and raw in ("0", "1"):
                self.set_value(tag, raw)
                continue
            if re.fullmatch(r"(register|count|onTime|totalOnTime)\d+", tag) and tag in self.values:
                if number(raw) is not None:
                    self.set_value(tag, raw)
        # A pulse time with no command for its relay waits for that relay's next pulse.
        for index, seconds in before.items():
            relay = self.relays.get(self.relay_tag(index))
            if relay:
                relay.pending = seconds

    def _apply_numbered(self, params):
        times = {}
        for key, raw in params:
            m = re.fullmatch(r"pulseTime(\d+)", key)
            if m and number(raw) is not None:
                times[m.group(1)] = number(raw)
        for key, raw in params:
            m = re.fullmatch(r"relay(\d+)State", key)
            if m and self.relay_tag(m.group(1)) in self.relays:
                self._relay_command(m.group(1), raw, times.get(m.group(1)))
            elif re.fullmatch(r"(register|count)\d+", key) and key in self.values:
                if number(raw) is not None:
                    self.set_value(key, raw)

    def _apply_original(self, params):
        seconds = None
        for key, raw in params:
            if key == "pulseTime" and number(raw) is not None:
                seconds = number(raw)
        for key, raw in params:
            if key == "relayState":
                self._relay_command("1", raw, seconds)
            elif key == "totalReboots" and raw == "0" and "totalreboots" in self.values:
                self.set_value("totalreboots", "0")

    def _relay_command(self, index, raw, seconds):
        tag = self.relay_tag(index)
        relay = self.relays[tag]
        now = self.clock.monotonic()
        on = self.values.get(tag) == "1"
        special = (
            self.api == API_400
            and firmware_tuple(self.firmware) >= SPECIAL_PULSE_FIRMWARE
            and raw in ("3", "7")
        )
        if raw in ("0", "1"):
            relay.pulse_end = None
            relay.off_after_pulse = False
            self.set_value(tag, raw)
        elif raw == "2" or (special and raw == "3" and not on):
            if seconds is None and relay.pending is not None:
                seconds = relay.pending
            relay.pending = None
            relay.pulse_end = now + (seconds if seconds is not None else relay.duration)
            self.set_value(tag, "1")
        elif raw == "5":
            relay.pulse_end = None
            self.set_value(tag, "0" if on else "1")
        elif special and raw == "7":
            if relay.pulse_end is not None:
                relay.off_after_pulse = True
            elif on:
                self.set_value(tag, "0")

    def clear_diagnostics(self, params):
        for key, raw in params:
            if key in self.diagnostics and raw == "0":
                self.diagnostics[key] = 0

    # ---- the outside world (control API) ----------------------------------------------------

    def force(self, tag, value):
        """Set any reading as the field would: an input closing, a sensor warming."""
        tag = self.from_custom(tag)
        if tag not in self.values and tag not in self.diagnostics:
            raise KeyError(tag)
        if tag in self.diagnostics:
            self.diagnostics[tag] = value
            return
        relay = self.relays.get(tag)
        if relay:
            relay.pulse_end = None
        self.set_value(tag, str(value))

    def snapshot(self):
        self.tick()
        return {
            "model": self.model,
            "api": self.api,
            "values": {t: self.value(t) for t in self.order},
            "diagnostics": dict(self.diagnostics),
            "pulsing": [t for t, r in self.relays.items() if r.pulse_end is not None],
            "pending_pulse": {t: r.pending for t, r in self.relays.items() if r.pending},
        }


def render_xml(items, declaration=True):
    body = "".join(f"<{k}>{v}</{k}>\n" for k, v in items)
    return (XML_DECL if declaration else "") + "<datavalues>\n" + body + "</datavalues>\n"


def render_json(items):
    return "{\n" + ",\n".join(f"{json.dumps(k)}:{json.dumps(v)}" for k, v in items) + "\n}\n"
