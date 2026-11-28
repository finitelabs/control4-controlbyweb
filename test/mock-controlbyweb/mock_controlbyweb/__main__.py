"""Run mock ControlByWeb modules.

Examples:
  python -m mock_controlbyweb --instance 18180=x410-e
  python -m mock_controlbyweb --config instances/all.json
  python -m mock_controlbyweb --list

A profile is a name from profiles/ or a path to a profile file. A config file is
{"host": "0.0.0.0", "instances": [{"port": 18180, "profile": "<name or path>", ...}, ...]},
where an instance may also set "password" (Basic auth on the state pages), "https_port" (the
same module over HTTPS with a self-signed certificate) and "remote" (Remote Services:
{"host", "port", "connection_string", "interval_s" or "interval_min", "on_change"}). A "remote"
without "host" and "port" takes them from --remote; with neither, Remote Services stays off.

Each instance answers the module's API on its port and the control API under /_mock/ (GET
/_mock lists the actions).
"""

import argparse
import asyncio
import json
import logging
import signal
import sys
from pathlib import Path

from .device import ROOT
from .server import Instance

PROFILES = ROOT / "profiles"


def load_profile(ref):
    path = Path(ref)
    if not path.suffix:
        path = PROFILES / f"{ref}.json"
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def parse_args(argv):
    ap = argparse.ArgumentParser(
        prog="python -m mock_controlbyweb",
        description=__doc__.split("\n\n")[0],
        epilog="\n\n".join(__doc__.split("\n\n")[1:]),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("--config", help="JSON file listing instances")
    ap.add_argument(
        "--instance",
        action="append",
        default=[],
        metavar="PORT=PROFILE",
        help="one instance; repeatable",
    )
    ap.add_argument("--host", default=None, help="address to listen on (default 0.0.0.0)")
    ap.add_argument(
        "--remote",
        default=None,
        metavar="HOST:PORT",
        help='Remote Services server for instances whose "remote" names none',
    )
    ap.add_argument("--list", action="store_true", help="list the bundled profiles")
    ap.add_argument("-v", "--verbose", action="store_true")
    return ap.parse_args(argv)


def remote_target(cfg, fallback):
    """An instance's Remote Services settings with a server filled in, or None for off."""
    cfg = dict(cfg)
    if "host" not in cfg or "port" not in cfg:
        if not fallback:
            return None
        host, _, port = fallback.rpartition(":")
        cfg["host"], cfg["port"] = host, int(port)
    return cfg


async def run(args):
    specs, host = [], args.host
    if args.config:
        with open(args.config, encoding="utf-8") as f:
            cfg = json.load(f)
        host = host or cfg.get("host")
        specs += [dict(i) for i in cfg["instances"]]
    for item in args.instance:
        port, _, ref = item.partition("=")
        specs.append({"port": int(port), "profile": ref})
    if not specs:
        print("no instances: pass --instance or --config (see --help)", file=sys.stderr)
        return 2
    instances = []
    for spec in specs:
        port, ref = int(spec.pop("port")), spec.pop("profile")
        if "remote" in spec:
            spec["remote"] = remote_target(spec["remote"], args.remote)
            if spec["remote"] is None:
                del spec["remote"]
        inst = Instance(load_profile(ref), host or "0.0.0.0", port, options=spec)
        await inst.start()
        d = inst.device
        extra = f", https {inst.https_port}" if inst.https_port else ""
        if inst.remote:
            extra += f", remote {inst.remote.host}:{inst.remote.port}"
        print(f"{port}: {Path(ref).stem} ({d.model}, {d.api} API{extra})", flush=True)
        instances.append(inst)
    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, stop.set)
    await stop.wait()
    for inst in instances:
        await inst.stop()
    return 0


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.WARNING)
    if args.list:
        for p in sorted(PROFILES.glob("*.json")):
            prof = load_profile(p)
            print(f"{p.stem:20} {prof['api']:9} {prof.get('firmware', ''):10} {prof['model']}")
        return 0
    return asyncio.run(run(args))


if __name__ == "__main__":
    sys.exit(main())
