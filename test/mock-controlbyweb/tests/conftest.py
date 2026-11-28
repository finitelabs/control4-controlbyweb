import asyncio
import base64
import json
import ssl
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from mock_controlbyweb.__main__ import load_profile  # noqa: E402
from mock_controlbyweb.device import FakeClock  # noqa: E402
from mock_controlbyweb.server import Instance  # noqa: E402


@pytest.fixture
def clock():
    return FakeClock()


@pytest.fixture
async def mock(clock):
    """Start an instance on a free port, driven by the fake clock (no background loop)."""
    started = []

    async def make(name="x410-e", **options):
        inst = Instance(load_profile(name), "127.0.0.1", 0, options, clock=clock, autorun=False)
        if "https_port" in options:
            inst.https_port = 0
        await inst.start()
        started.append(inst)
        return inst

    yield make
    for inst in started:
        await inst.stop()


class Reply:
    def __init__(self, raw):
        self.raw = raw
        if raw.startswith(b"HTTP/"):
            head, _, self.body = raw.partition(b"\r\n\r\n")
            lines = head.decode().split("\r\n")
            self.status = int(lines[0].split(" ")[1])
            self.headers = {}
            for line in lines[1:]:
                k, _, v = line.partition(":")
                self.headers[k.strip().lower()] = v.strip()
        else:
            self.status, self.headers, self.body = None, {}, raw

    @property
    def text(self):
        return self.body.decode()

    def json(self):
        return json.loads(self.body)


async def get(inst, target, password=None, https=False, read_all=False):
    """One GET on a fresh connection; returns the raw reply parsed."""
    ctx = None
    port = inst.port
    if https:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        port = inst.https_port
    reader, writer = await asyncio.open_connection("127.0.0.1", port, ssl=ctx)
    head = f"GET {target} HTTP/1.1\r\nHost: module\r\n"
    if password is not None:
        head += "Authorization: Basic " + base64.b64encode(f"admin:{password}".encode()).decode()
        head += "\r\n"
    writer.write((head + "\r\n").encode())
    await writer.drain()
    raw = b""
    while True:
        try:
            chunk = await asyncio.wait_for(reader.read(65536), 0.5)
        except asyncio.TimeoutError:
            break
        if not chunk:
            break
        raw += chunk
        if not read_all and b"\r\n\r\n" in raw:
            head_part, _, body = raw.partition(b"\r\n\r\n")
            length = [
                int(line.split(b":")[1])
                for line in head_part.split(b"\r\n")
                if line.lower().startswith(b"content-length:")
            ]
            if length and len(body) >= length[0]:
                break
    writer.close()
    return Reply(raw)


def xml_values(text):
    import re

    return dict(re.findall(r"<(\w+)>([^<]*)</\1>", text))


def tick(inst, clock, seconds, step=0.05):
    t = 0.0
    while t < seconds - 1e-9:
        clock.advance(step)
        inst.device.tick()
        t += step
