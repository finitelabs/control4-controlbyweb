#!/usr/bin/env python3
"""Write the ControlByWeb answers the Lua suites serve, one folder per mock profile.

Each profile under test/mock-controlbyweb/profiles is booted in the mock's module model (no server)
and its pages written to test/fixtures/controlbyweb/<profile>/: state.xml as the driver reads it
(with showUnits=1), state.json, customState.xml and diagnostics.xml where the module serves them.
The mock stays the one model of the modules; the Lua fake only replays and edits these pages.

Usage:
  python3 test/gen_controlbyweb_fixtures.py          write the fixtures
  python3 test/gen_controlbyweb_fixtures.py --check  fail if a fixture differs from a fresh generation
"""

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
MOCK = ROOT / "mock-controlbyweb"
OUT = ROOT / "fixtures" / "controlbyweb"

sys.path.insert(0, str(MOCK))

from mock_controlbyweb.device import (  # noqa: E402
    API_400,
    Device,
    FakeClock,
    render_json,
    render_xml,
)


def answers(profile):
    """The page bodies a freshly booted module serves."""
    device = Device(profile, FakeClock())
    declaration = device.api == API_400
    pages = {"state.xml": render_xml(device.state_items(units=True), declaration)}
    if device.api == API_400:
        pages["state.json"] = render_json(device.state_items(json_extra=True))
    if device.has_custom_state():
        pages["customState.xml"] = render_xml(device.state_items(custom=True), declaration)
    if device.has_diagnostics():
        pages["diagnostics.xml"] = render_xml(device.diagnostics_items(), declaration)
    summary = {"model": device.model, "api": device.api}
    if device.headerless:
        summary["headerless"] = True
    pages["profile.json"] = json.dumps(summary, indent=1) + "\n"
    return pages


def generate():
    """Map of fixture path to its text, for every profile."""
    files = {}
    for path in sorted((MOCK / "profiles").glob("*.json")):
        profile = json.loads(path.read_text())
        for name, body in answers(profile).items():
            files[OUT / path.stem / name] = body
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", action="store_true", help="compare instead of writing")
    args = parser.parse_args()

    files = generate()
    if args.check:
        stale = [p for p, text in files.items() if not p.exists() or p.read_text() != text]
        known = set(files)
        extra = [p for p in OUT.rglob("*") if p.is_file() and p not in known]
        for p in stale:
            print(f"differs from the mock: {p.relative_to(ROOT.parent)}")
        for p in extra:
            print(f"not written by the mock: {p.relative_to(ROOT.parent)}")
        if stale or extra:
            print("Run make gen-controlbyweb-fixtures and commit the result.")
            return 1
        return 0
    for p, text in files.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
    for p in OUT.rglob("*"):
        if p.is_file() and p not in files:
            p.unlink()
    print(f"Wrote {len(files)} fixtures to {OUT.relative_to(ROOT.parent)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
