import asyncio

import pytest
from conftest import get, xml_values


class Server:
    """A Remote Services server: records what arrives, answers ACK when told to."""

    def __init__(self, ack=True, reply=b"ACK"):
        self.ack = ack
        self.reply = reply
        self.data = b""
        self.connections = 0
        self.writer = None
        self.got = asyncio.Event()

    async def start(self):
        self.srv = await asyncio.start_server(self.handle, "127.0.0.1", 0)
        self.port = self.srv.sockets[0].getsockname()[1]

    async def handle(self, reader, writer):
        self.connections += 1
        self.writer = writer
        while True:
            chunk = await reader.read(4096)
            if not chunk:
                break
            self.data += chunk
            if self.ack and chunk.rstrip().endswith(b"</datavalues>"):
                writer.write(self.reply)
            self.got.set()

    async def wait(self, needle, timeout=3.0):
        async def until():
            while needle not in self.data:
                self.got.clear()
                await self.got.wait()

        await asyncio.wait_for(until(), timeout)

    async def stop(self):
        self.srv.close()


@pytest.fixture
async def server():
    s = Server()
    await s.start()
    yield s
    await s.stop()


def remote(server, **extra):
    cfg = {"host": "127.0.0.1", "port": server.port, "connection_string": "[id]:mock"}
    cfg.update(extra)
    return cfg


async def test_connects_and_sends_connection_string_then_state(mock, server):
    inst = await mock("x410-e", remote=remote(server, interval_s=60))
    await server.wait(b"</datavalues>")
    assert server.data.startswith(b'[id]:mock<?xml version="1.0"')
    assert xml_values(server.data.decode())["relay1"] == "0"
    await asyncio.sleep(0.1)
    assert inst.remote.status()["acks"] == 1


async def test_sends_state_on_change(mock, server):
    inst = await mock("x410-e", remote=remote(server, interval_s=60))
    await server.wait(b"</datavalues>")
    server.data = b""
    inst.device.force("digitalInput1", 1)
    await server.wait(b"</datavalues>")
    assert not server.data.startswith(b"[id]")
    assert xml_values(server.data.decode())["digitalInput1"] == "1"


async def test_resends_connection_string_every_interval(mock, server):
    await mock("x410-e", remote=remote(server, interval_s=0.2))
    await server.wait(b"[id]:mock")
    server.data = b""
    await server.wait(b"[id]:mock")
    assert server.connections == 1


async def test_closes_without_ack_and_reconnects(mock):
    s = Server(ack=False)
    await s.start()
    try:
        inst = await mock("x410-e", remote=remote(s, interval_s=0.3, ack_timeout_s=0.2))
        await s.wait(b"</datavalues>")
        await asyncio.sleep(0.9)
        assert s.connections >= 2
        assert inst.remote.status()["acks"] == 0
    finally:
        await s.stop()


async def test_stray_bytes_before_ack_are_skipped(mock):
    s = Server(reply=b"hello\r\nACK")
    await s.start()
    try:
        inst = await mock("x410-e", remote=remote(s, interval_s=0.3, ack_timeout_s=0.5))
        await asyncio.sleep(1.2)
        status = inst.remote.status()
        assert status["acks"] >= 2
        assert s.connections == 1
    finally:
        await s.stop()


async def test_server_can_send_commands_on_the_link(mock, server):
    inst = await mock("x410-e", remote=remote(server, interval_s=60))
    await server.wait(b"</datavalues>")
    server.data = b""
    server.writer.write(b"GET /state.xml?relay2=1 HTTP/1.1\r\n\r\n")
    await server.wait(b"HTTP/1.1 200 OK")
    await server.wait(b"</datavalues>")
    assert inst.device.values["relay2"] == "1"


async def test_retries_when_the_server_is_away(mock):
    s = Server()
    await s.start()
    port = s.port
    await s.stop()
    inst = await mock(
        "x410-e", remote={"host": "127.0.0.1", "port": port, "interval_s": 0.1, "on_change": True}
    )
    await asyncio.sleep(0.3)
    assert inst.remote.status()["connected"] is False
    assert inst.remote.status()["connects"] == 0


async def test_down_takes_the_link_down_and_up_reconnects(mock, server):
    inst = await mock("x410-e", remote=remote(server, interval_s=60))
    await server.wait(b"</datavalues>")
    assert server.connections == 1
    await get(inst, "/_mock/down")
    await asyncio.sleep(0.3)
    assert not inst.remote.status()["connected"]
    sent = len(server.data)
    inst.device.force("digitalInput1", "1")
    await asyncio.sleep(0.3)
    assert len(server.data) == sent and server.connections == 1
    await get(inst, "/_mock/up")
    await asyncio.wait_for(_until(lambda: server.connections == 2), 2.0)
    assert inst.remote.status()["connected"]


async def _until(cond):
    while not cond():
        await asyncio.sleep(0.02)


async def test_down_while_a_request_is_arriving_on_the_link_keeps_it_recoverable(mock, server):
    inst = await mock("x410-e", remote=remote(server, interval_s=60))
    await server.wait(b"</datavalues>")
    for _ in range(10):
        await asyncio.wait_for(_until(lambda: inst.remote.status()["connected"]), 2.0)
        _, http = await asyncio.open_connection("127.0.0.1", inst.port)
        # The down request and a request on the link arrive in the same loop tick.
        http.write(b"GET /_mock/down HTTP/1.1\r\nHost: module\r\n\r\n")
        server.writer.write(b"GET /state.xml HTTP/1.1\r\n\r\n")
        await asyncio.sleep(0.1)
        http.close()
        assert not inst.remote.task.done()
        await get(inst, "/_mock/up")
    await asyncio.wait_for(_until(lambda: inst.remote.status()["connected"]), 2.0)
    assert not inst.remote.task.done()
