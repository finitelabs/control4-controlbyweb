"""The Advanced Network setup page's values and submit, which turn Remote Services on and off."""

import asyncio
import base64
from urllib.parse import urlencode

from conftest import get
from test_remote_services import server  # noqa: F401


async def post(inst, target, fields, password=None):
    body = urlencode(fields).encode()
    reader, writer = await asyncio.open_connection("127.0.0.1", inst.port)
    head = f"POST {target} HTTP/1.1\r\nHost: module\r\nContent-Length: {len(body)}\r\n"
    head += "Content-Type: application/x-www-form-urlencoded\r\n"
    if password is not None:
        head += "Authorization: Basic " + base64.b64encode(f"admin:{password}".encode()).decode()
        head += "\r\n"
    writer.write((head + "\r\n").encode() + body)
    await writer.drain()
    raw = await asyncio.wait_for(reader.read(65536), 2)
    writer.close()
    return int(raw.split(b" ")[1])


def served(values):
    """The fields as the page fills them from adv-network.json."""
    form = {}
    for marker, entry in values.items():
        kind, name, *choice = marker.split(" ")
        if kind == "t":
            form[name] = entry[0]
        elif entry[0] in ("checked", "selected"):
            form[name] = choice[0]
    return form


async def test_values_need_the_login(mock):
    inst = await mock("x410-e", password="pw")
    assert (await get(inst, "/adv-network.json")).status == 401
    reply = await get(inst, "/adv-network.json", password="pw")
    assert reply.status == 200
    form = served(reply.json())
    assert form["gen1_remoteServicesEnabled"] == "0"
    assert form["gen1_rmtSrvHostName"] == "devices.controlbyweb.cloud"
    assert form["gen1_rmtSrvVersion"] == "2"


async def test_submit_needs_the_login(mock):
    inst = await mock("x410-e", password="pw")
    assert await post(inst, "/adv-network.srv", {"gen1_remoteServicesEnabled": "1"}) == 401
    assert inst.setup["gen1_remoteServicesEnabled"] == "0"


async def test_older_models_have_no_setup_values(mock):
    inst = await mock("webrelay-original")
    reply = await get(inst, "/adv-network.json")
    assert b"404 Not Found" in reply.body


async def test_submit_turns_remote_services_on_and_off(mock, server):
    inst = await mock("x410-e", password="pw")
    form = served((await get(inst, "/adv-network.json", password="pw")).json())
    form.update(
        gen1_remoteServicesEnabled="1",
        gen1_rmtSrvVersion="1",
        gen1_rmtSrvUseClientCert="0",
        gen1_rmtSrvHostName="127.0.0.1",
        gen1_rmtSrvPort=str(server.port),
        gen1_rmtSrvInterval="1",
    )
    assert await post(inst, "/adv-network.srv", form, password="pw") == 200
    await server.wait(b"</datavalues>")
    assert inst.setup["gen1_snmpV3AgentAuthPass"] == "snmp-pass"

    form["gen1_remoteServicesEnabled"] = "0"
    assert await post(inst, "/adv-network.srv", form, password="pw") == 200
    await asyncio.sleep(0.1)
    assert inst.remote is None


async def test_version_2_does_not_link(mock):
    inst = await mock("x410-e")
    form = served((await get(inst, "/adv-network.json")).json())
    form.update(gen1_remoteServicesEnabled="1", gen1_rmtSrvHostName="127.0.0.1", gen1_rmtSrvPort="9")
    assert await post(inst, "/adv-network.srv", form) == 200
    await asyncio.sleep(0.05)
    assert inst.remote is None
