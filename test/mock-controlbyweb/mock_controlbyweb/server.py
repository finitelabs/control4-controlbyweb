"""HTTP (and HTTPS) front end for one mock module, plus the control API.

The module side answers GET requests the way the module's documented API and the measured
firmware do: a missing page is HTTP 200 with an HTML body, the original WebRelay answers
state.xml with no HTTP headers at all, and noReply=1 suppresses the state reply on the older
models. The control API lives under /_mock/, a path a module never serves, and plays the field:
an input closing, a sensor reading, the link dropping.

A 400 Series module also serves its Advanced Network setup page's values at adv-network.json and
takes the page's submit at adv-network.srv, both behind the login. ControlByWeb does not publish
these as an API; the mock models them as the X-410-E's firmware 3.06 serves them. A submit sets
each field it sends, and Remote Services starts, moves or stops to match.
"""

import asyncio
import base64
import json
import logging
import ssl
import subprocess
import tempfile
from pathlib import Path
from urllib.parse import parse_qsl, unquote, urlsplit

from .device import API_400, API_ORIGINAL, Device, render_json, render_xml
from .remote import RemoteServices

log = logging.getLogger("mock_controlbyweb")

NOT_FOUND_HTML = (
    "<html><head><title>404 Not Found</title></head>"
    "<body><h1>404 Not Found</h1><p>CBW Web Server</p></body></html>"
)
REALM = "ControlByWeb"
KEEP_ALIVE_S = 60

# The Advanced Network setup fields a new module comes with, as adv-network.json marks them: "r" a
# radio button, "s" a choice, "t" text. Remote Services is off and set for ControlByWeb's cloud.
SETUP_FIELDS = {
    "gen1_remoteServicesEnabled": ("r", "0"),
    "gen1_rmtSrvVersion": ("s", "2"),
    "gen1_rmtSrvUseClientCert": ("s", "1"),
    "gen1_rmtSrvHostName": ("t", "devices.controlbyweb.cloud"),
    "gen1_rmtSrvPort": ("t", "8000"),
    "gen1_rmtSrvConnString": ("t", ""),
    "gen1_rmtSrvInterval": ("t", "30"),
    "gen1_snmpV3AgentAuthPass": ("t", "snmp-pass"),
    "gen1_mtu": ("t", "1500"),
}
CHOICES = {
    "gen1_remoteServicesEnabled": ("0", "1"),
    "gen1_rmtSrvVersion": ("1", "2"),
    "gen1_rmtSrvUseClientCert": ("0", "1"),
}


def response(status, body=b"", content_type="text/html", extra=None):
    reason = {200: "OK", 401: "Unauthorized", 400: "Bad Request"}.get(status, "OK")
    head = [
        f"HTTP/1.1 {status} {reason}",
        f"Keep-Alive: timeout={KEEP_ALIVE_S}",
        "Cache-Control: no-store",
        f"Content-Type: {content_type}",
        f"Content-Length: {len(body)}",
    ]
    head += extra or []
    return ("\r\n".join(head) + "\r\n\r\n").encode() + body


def self_signed(directory):
    """A throwaway certificate, as a module's own self-signed one."""
    cert, key = Path(directory) / "cert.pem", Path(directory) / "key.pem"
    subprocess.run(
        [
            "openssl",
            "req",
            "-x509",
            "-newkey",
            "rsa:2048",
            "-nodes",
            "-days",
            "30",
            "-subj",
            "/CN=controlbyweb-mock",
            "-keyout",
            str(key),
            "-out",
            str(cert),
        ],
        check=True,
        capture_output=True,
    )
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.maximum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(cert, key)
    return ctx


class Instance:
    """One module on one port."""

    def __init__(self, profile, host="0.0.0.0", port=80, options=None, clock=None, autorun=True):
        self.options = dict(options or {})
        self.host, self.port = host, port
        self.https_port = self.options.get("https_port")
        self.password = self.options.get("password")
        self.autorun = autorun
        self.down = False
        self.servers = []
        self.loop_task = None
        self.tmp = None
        self.device = Device(profile, clock, on_change=self._changed)
        self.remote = None
        self.setup = {name: value for name, (_, value) in SETUP_FIELDS.items()}
        self.submits = []
        if self.options.get("remote"):
            cfg = self.options["remote"]
            self.remote = RemoteServices(self, cfg)
            self.setup.update(
                gen1_remoteServicesEnabled="1",
                gen1_rmtSrvVersion="1",
                gen1_rmtSrvUseClientCert="0",
                gen1_rmtSrvHostName=cfg["host"],
                gen1_rmtSrvPort=str(cfg["port"]),
            )

    # ---- lifecycle --------------------------------------------------------------------------

    async def start(self):
        self.servers.append(await asyncio.start_server(self.serve, self.host, self.port))
        if self.port == 0:
            self.port = self.servers[0].sockets[0].getsockname()[1]
        if self.https_port is not None:
            self.tmp = tempfile.TemporaryDirectory()
            ctx = self_signed(self.tmp.name)
            srv = await asyncio.start_server(self.serve, self.host, self.https_port, ssl=ctx)
            if self.https_port == 0:
                self.https_port = srv.sockets[0].getsockname()[1]
            self.servers.append(srv)
        if self.autorun:
            self.loop_task = asyncio.create_task(self.loop())
        if self.remote:
            self.remote.start()

    async def stop(self):
        if self.remote:
            await self.remote.stop()
        if self.loop_task:
            self.loop_task.cancel()
        for srv in self.servers:
            srv.close()
            await srv.wait_closed()
        if self.tmp:
            self.tmp.cleanup()

    async def loop(self):
        while True:
            self.device.tick()
            await asyncio.sleep(0.02)

    def _changed(self):
        if self.remote:
            self.remote.state_changed()

    # ---- HTTP -------------------------------------------------------------------------------

    async def serve(self, reader, writer):
        try:
            while True:
                try:
                    head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), KEEP_ALIVE_S)
                except (asyncio.IncompleteReadError, asyncio.TimeoutError, ConnectionError):
                    break
                lines = head.decode("latin-1").split("\r\n")
                parts = lines[0].split(" ")
                if self.down and not (len(parts) > 1 and parts[1].startswith("/_mock")):
                    await self.silent(reader)
                    break
                headers = {}
                for line in lines[1:]:
                    name, _, value = line.partition(":")
                    if name:
                        headers[name.strip().lower()] = value.strip()
                if len(parts) < 2:
                    writer.write(response(400))
                    break
                body = b""
                try:
                    length = int(headers.get("content-length") or 0)
                    if length > 0:
                        body = await reader.readexactly(length)
                except (ValueError, asyncio.IncompleteReadError, ConnectionError):
                    break
                reply, close = self.handle(parts[0], parts[1], headers, body)
                writer.write(reply)
                await writer.drain()
                if close:
                    break
        finally:
            try:
                writer.close()
                await writer.wait_closed()
            except (ConnectionError, ssl.SSLError):
                pass

    async def silent(self, reader):
        """Hold a request unanswered while down, as a module off the network would."""
        while self.down:
            try:
                data = await asyncio.wait_for(reader.read(4096), 0.1)
            except asyncio.TimeoutError:
                continue
            except ConnectionError:
                return
            if not data:
                return

    def authorized(self, headers):
        if not self.password:
            return True
        auth = headers.get("authorization", "")
        if not auth.lower().startswith("basic "):
            return False
        try:
            _, _, password = base64.b64decode(auth[6:]).decode().partition(":")
        except ValueError:
            return False
        return password == self.password

    def unauthorized(self):
        return response(401, b"401 Unauthorized", extra=[f'WWW-Authenticate: Basic realm="{REALM}"'])

    def handle(self, method, target, headers, body=b""):
        """Return (bytes to send, close the connection after)."""
        url = urlsplit(target)
        path = unquote(url.path)
        params = parse_qsl(url.query, keep_blank_values=True)
        if path.startswith("/_mock"):
            return self.mock(path, params), False
        if path in ("/adv-network.json", "/adv-network.srv") and self.device.api == API_400:
            if not self.authorized(headers):
                return self.unauthorized(), False
            if path == "/adv-network.json" and method == "GET":
                return response(200, json.dumps(self.setup_values()).encode(), "application/json"), False
            if path == "/adv-network.srv" and method == "POST":
                self.submit(dict(parse_qsl(body.decode("latin-1"), keep_blank_values=True)))
                return response(200, b"", "text/html"), False
        if method != "GET":
            return response(200, NOT_FOUND_HTML.encode()), False
        d = self.device
        name = path.lstrip("/")
        stem, _, ext = name.rpartition(".")
        if stem == "diagnostics" and ext in ("xml", "json") and d.has_diagnostics():
            if d.api != API_400:
                d.clear_diagnostics(params)
            return self.page(d.diagnostics_items(json_extra=(ext == "json")), ext), False
        pages = {"state": False}
        if d.has_custom_state():
            pages["customState"] = True
        if d.api == API_ORIGINAL:
            pages["stateFull"] = False
        if stem not in pages or ext not in ("xml", "json") or (ext == "json" and d.api != API_400):
            return response(200, NOT_FOUND_HTML.encode()), False
        if not self.authorized(headers):
            return self.unauthorized(), False
        custom = pages[stem]
        commands = [(k, v) for k, v in params if k not in ("showUnits", "noReply")]
        if commands:
            d.apply(commands, custom=custom)
        if d.api != API_400 and ("noReply", "1") in params:
            if d.api == API_ORIGINAL and stem == "state":
                return b"", True
            return response(200, b"", "text/xml"), False
        units = ("showUnits", "1") in params
        items = d.state_items(custom=custom, units=units, json_extra=(ext == "json"))
        if d.api == API_ORIGINAL and stem == "state":
            # The original WebRelay's state.xml reply carries no HTTP headers.
            return render_xml(items, declaration=False).encode(), True
        return self.page(items, ext), False

    # ---- setup pages ------------------------------------------------------------------------

    def setup_values(self):
        values = {}
        for name, value in self.setup.items():
            kind = SETUP_FIELDS[name][0]
            if kind == "t":
                values[f"t {name}"] = [value, "80"]
                continue
            mark = "checked" if kind == "r" else "selected"
            for choice in CHOICES[name]:
                values[f"{kind} {name} {choice}"] = [mark if choice == value else ""]
        return values

    def submit(self, fields):
        self.submits.append(fields)
        for name, value in fields.items():
            if name in self.setup:
                self.setup[name] = value
        asyncio.get_running_loop().create_task(self.apply_setup())

    async def apply_setup(self):
        """Start, move or stop Remote Services as the setup now says."""
        if self.remote:
            await self.remote.stop()
            self.remote = None
        s = self.setup
        if s["gen1_remoteServicesEnabled"] != "1" or s["gen1_rmtSrvVersion"] != "1":
            return
        cfg = {
            "host": s["gen1_rmtSrvHostName"],
            "port": int(s["gen1_rmtSrvPort"]),
            "connection_string": s["gen1_rmtSrvConnString"],
            "interval_min": float(s["gen1_rmtSrvInterval"]),
        }
        cfg.update(self.options.get("remote_overrides") or {})
        self.remote = RemoteServices(self, cfg)
        self.remote.start()

    def page(self, items, ext):
        if ext == "json":
            return response(200, render_json(items).encode(), "application/json")
        declaration = self.device.api == API_400
        return response(200, render_xml(items, declaration).encode(), "text/xml")

    # ---- control API ------------------------------------------------------------------------

    def mock(self, path, params):
        d = self.device
        action = path[len("/_mock") :].strip("/")
        try:
            if action == "":
                body = {
                    "actions": {
                        "/_mock/state": "the module's readings, pulses and pending pulse times",
                        "/_mock/set?<tag>=<value>": "set readings as the field would",
                        "/_mock/down": "hold module requests unanswered (a module off the network)",
                        "/_mock/up": "answer again",
                        "/_mock/remote": "the Remote Services link: connects, ACKs, sends",
                        "/_mock/setup": "the Advanced Network setup fields and the submits taken",
                    }
                }
            elif action == "state":
                body = d.snapshot()
            elif action == "set":
                for tag, value in params:
                    d.force(tag, value)
                body = d.snapshot()
            elif action == "down":
                self.down = True
                if self.remote:
                    self.remote.went_down()
                body = {"down": True}
            elif action == "up":
                self.down = False
                body = {"down": False}
            elif action == "remote":
                body = self.remote.status() if self.remote else {"enabled": False}
            elif action == "setup":
                body = {"fields": self.setup, "submits": len(self.submits)}
            else:
                return response(
                    200, json.dumps({"error": "no such action"}).encode(), "application/json"
                )
        except KeyError as e:
            body = {"error": f"no such reading: {e.args[0]}"}
        return response(200, json.dumps(body).encode(), "application/json")
