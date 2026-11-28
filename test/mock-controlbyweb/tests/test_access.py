import asyncio
import json
import ssl
from pathlib import Path

import pytest
from conftest import get, xml_values

from mock_controlbyweb.__main__ import remote_target


async def test_password_guards_state_pages(mock):
    inst = await mock("x410-e", password="webrelay")
    r = await get(inst, "/state.xml")
    assert r.status == 401
    assert r.headers["www-authenticate"].startswith("Basic ")
    assert (await get(inst, "/state.xml", password="wrong")).status == 401
    assert (await get(inst, "/state.xml?relay1=1", password="wrong")).status == 401
    assert inst.device.values["relay1"] == "0"
    ok = await get(inst, "/state.xml?relay1=1", password="webrelay")
    assert ok.status == 200 and xml_values(ok.text)["relay1"] == "1"
    assert (await get(inst, "/customState.json", password="webrelay")).status == 200


async def test_no_password_means_open(mock):
    inst = await mock("x410-e")
    assert (await get(inst, "/state.xml")).status == 200


async def test_https_serves_the_same_module(mock):
    inst = await mock("x410-e", https_port=0)
    await get(inst, "/state.xml?relay2=1")
    r = await get(inst, "/state.json", https=True)
    assert r.status == 200 and r.json()["relay2"] == "1"


async def test_https_negotiates_tls_1_2(mock):
    inst = await mock("x410-e", https_port=0)
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    _, writer = await asyncio.open_connection("127.0.0.1", inst.https_port, ssl=ctx)
    assert writer.get_extra_info("ssl_object").version() == "TLSv1.2"
    writer.close()


async def test_control_api_sets_readings_and_drops_the_link(mock):
    inst = await mock("x405")
    r = await get(inst, "/_mock/set?oneWireSensor2=55.0&atticTemp=1")
    assert "error" in r.json()
    await get(inst, "/_mock/set?oneWireSensor2=55.0")
    assert xml_values((await get(inst, "/state.xml")).text)["oneWireSensor2"] == "55.0"
    await get(inst, "/_mock/set?serverRoomHumidity=60.0")
    assert inst.device.values["oneWireSensor2"] == "60.0"
    await get(inst, "/_mock/down")
    assert (await get(inst, "/state.xml")).raw == b""
    await get(inst, "/_mock/up")
    assert (await get(inst, "/state.xml")).status == 200
    assert "actions" in (await get(inst, "/_mock")).json()
    assert (await get(inst, "/_mock/state")).json()["model"] == "X-405"


async def test_down_holds_requests_open_without_answering(mock):
    inst = await mock("x410-e")
    await get(inst, "/_mock/down")
    reader, writer = await asyncio.open_connection("127.0.0.1", inst.port)
    writer.write(b"GET /state.xml HTTP/1.1\r\nHost: module\r\n\r\n")
    await writer.drain()
    with pytest.raises(asyncio.TimeoutError):
        await asyncio.wait_for(reader.read(1), 0.5)
    assert not reader.at_eof()
    await get(inst, "/_mock/up")
    assert await asyncio.wait_for(reader.read(1), 1.0) == b""
    writer.close()
    assert (await get(inst, "/state.xml")).status == 200


async def test_a_request_body_does_not_desync_keep_alive(mock):
    inst = await mock("x410-e")
    reader, writer = await asyncio.open_connection("127.0.0.1", inst.port)
    writer.write(b"POST /state.xml HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello")
    writer.write(b"GET /state.xml HTTP/1.1\r\nHost: module\r\n\r\n")
    await writer.drain()
    data = b""
    while data.count(b"HTTP/1.1 200") < 2:
        data += await asyncio.wait_for(reader.read(65536), 1.0)
    assert b"<relay1>" in data
    writer.close()


def test_remote_services_server_comes_from_the_command_line_or_stays_off():
    cfg = {"connection_string": "[id]:mock", "interval_s": 60}
    assert remote_target(cfg, None) is None
    assert remote_target(cfg, "10.1.2.3:9100")["host"] == "10.1.2.3"
    assert remote_target(cfg, "10.1.2.3:9100")["port"] == 9100
    named = dict(cfg, host="h", port=1)
    assert remote_target(named, "10.1.2.3:9100")["host"] == "h"


def test_all_instances_cover_password_https_and_remote_services():
    with open(Path(__file__).resolve().parent.parent / "instances" / "all.json") as f:
        instances = json.load(f)["instances"]
    assert any(i.get("password") and i.get("https_port") for i in instances)
    assert any("remote" in i for i in instances)
