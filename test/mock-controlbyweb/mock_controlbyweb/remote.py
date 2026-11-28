"""Remote Services, version 1: the module connects out to a server.

On connecting, and again every connection interval while connected, the module sends its
connection string followed by its state.xml, and closes the link when the server does not answer
"ACK" within 10 seconds. With "on_change" set (a "send device state" task on an I/O change), a
state change sends state.xml on the open link. The server may send HTTP GET requests on the same
link; each gets the answer the web server would give. A failed or closed link is retried at the
next interval. While the mock is taken down (/_mock/down) the link is closed and nothing is sent or
answered; it reconnects as soon as the mock is up again.
"""

import asyncio
import logging

from .device import render_xml

log = logging.getLogger("mock_controlbyweb")

ACK_TIMEOUT_S = 10


class RemoteServices:
    def __init__(self, instance, cfg):
        self.instance = instance
        self.host = cfg["host"]
        self.port = int(cfg["port"])
        self.connection_string = cfg.get("connection_string", "")
        self.interval = float(cfg.get("interval_s", 60 * float(cfg.get("interval_min", 1))))
        self.on_change = bool(cfg.get("on_change", True))
        self.ack_timeout = float(cfg.get("ack_timeout_s", ACK_TIMEOUT_S))
        self.task = None
        self.writer = None
        self.connects = 0
        self.acks = 0
        self.sent_states = 0
        self.ack_deadline = None
        self.wake = asyncio.Event()

    def start(self):
        self.task = asyncio.create_task(self.run())

    async def stop(self):
        if self.task:
            self.task.cancel()
            try:
                await self.task
            except (asyncio.CancelledError, Exception):
                pass
        self.close()

    def status(self):
        return {
            "enabled": True,
            "connected": self.writer is not None,
            "connects": self.connects,
            "acks": self.acks,
            "states_sent": self.sent_states,
        }

    def close(self):
        if self.writer:
            self.writer.close()
        self.writer = None

    def state_xml(self):
        d = self.instance.device
        return render_xml(d.state_items(), declaration=d.api == "400")

    def send_state(self):
        if self.writer and not self.instance.down:
            self.writer.write(self.state_xml().encode())
            self.sent_states += 1

    def state_changed(self):
        if self.on_change and self.writer:
            self.send_state()

    def send_connection_string(self):
        self.writer.write(self.connection_string.encode())
        self.send_state()
        self.ack_deadline = asyncio.get_running_loop().time() + self.ack_timeout

    async def wait_up(self):
        while self.instance.down:
            await asyncio.sleep(0.05)

    async def run(self):
        while True:
            await self.wait_up()
            try:
                reader, self.writer = await asyncio.open_connection(self.host, self.port)
            except OSError as e:
                log.debug("remote services connect failed: %s", e)
                self.writer = None
                await self.sleep_interval()
                continue
            self.connects += 1
            try:
                await self.session(reader)
            except (ConnectionError, asyncio.IncompleteReadError):
                pass
            finally:
                self.close()
            if self.instance.down:
                continue  # reconnect as soon as the module is back up
            await self.sleep_interval()

    async def sleep_interval(self):
        end = asyncio.get_running_loop().time() + self.interval
        while not self.instance.down and asyncio.get_running_loop().time() < end:
            await asyncio.sleep(min(0.05, end - asyncio.get_running_loop().time()))

    async def session(self, reader):
        loop = asyncio.get_running_loop()
        self.send_connection_string()
        next_send = loop.time() + self.interval
        buffer = b""
        while True:
            if self.instance.down:
                return
            timeout = (
                min(next_send, self.ack_deadline or next_send, loop.time() + 0.1) - loop.time()
            )
            try:
                chunk = await asyncio.wait_for(reader.read(1024), max(0.01, timeout))
            except asyncio.TimeoutError:
                chunk = None
            now = loop.time()
            if chunk == b"":
                return
            if chunk:
                buffer += chunk
                buffer = self.consume(buffer)
            if self.ack_deadline is not None and now >= self.ack_deadline:
                log.debug("remote services: no ACK, closing")
                return
            if now >= next_send:
                self.send_connection_string()
                next_send = now + self.interval

    def consume(self, buffer):
        """Take ACKs and GET requests off the front of what the server sent."""
        while True:
            if buffer.startswith(b"ACK"):
                self.acks += 1
                self.ack_deadline = None
                buffer = buffer[3:]
                continue
            if buffer.startswith(b"GET ") and b"\r\n\r\n" in buffer:
                head, _, buffer = buffer.partition(b"\r\n\r\n")
                lines = head.decode("latin-1").split("\r\n")
                headers = {}
                for line in lines[1:]:
                    name, _, value = line.partition(":")
                    headers[name.strip().lower()] = value.strip()
                reply, _ = self.instance.handle("GET", lines[0].split(" ")[1], headers)
                self.writer.write(reply)
                continue
            stripped = buffer.lstrip(b"\r\n ")
            if stripped is not buffer and len(stripped) != len(buffer):
                buffer = stripped
                continue
            if buffer.startswith(b"GET "):
                return buffer
            # Skip anything else the server sent until an ACK or a request starts.
            starts = [i for i in (buffer.find(b"ACK"), buffer.find(b"GET ")) if i > 0]
            if starts:
                buffer = buffer[min(starts) :]
                continue
            return buffer[-3:]
