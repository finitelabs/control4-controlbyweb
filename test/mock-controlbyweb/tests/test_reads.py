import json

from conftest import get, xml_values

from mock_controlbyweb.__main__ import PROFILES, load_profile


async def test_state_xml_matches_the_400_series_layout(mock):
    inst = await mock("x410-e")
    r = await get(inst, "/state.xml")
    assert r.status == 200
    assert r.headers["content-type"] == "text/xml"
    assert r.text.startswith('<?xml version="1.0" encoding="utf-8" ?>\n<datavalues>\n')
    v = xml_values(r.text)
    assert list(v)[:4] == ["digitalInput1", "digitalInput2", "digitalInput3", "digitalInput4"]
    assert v["relay1"] == "0" and v["oneWireSensor1"] == "71.6" and v["vin"] == "1.9"
    assert v["serialNumber"] == "00:0C:C8:A1:00:01"
    assert int(v["utcTime"]) > 0 and v["timezoneOffset"] == "-25200"
    assert "minRecRefresh" not in v


async def test_state_json_adds_min_rec_refresh(mock):
    inst = await mock("x410-e")
    r = await get(inst, "/state.json")
    assert r.headers["content-type"] == "application/json"
    data = r.json()
    assert data["minRecRefresh"] == "3"
    assert all(isinstance(v, str) for v in data.values())


async def test_show_units_appends_units_except_unreadable(mock):
    inst = await mock("x405")
    v = xml_values((await get(inst, "/state.xml?showUnits=1")).text)
    assert v["oneWireSensor1"] == "68.4 F"
    assert v["oneWireSensor2"] == "41.5 %"
    assert v["oneWireSensor3"] == "20.2 C"
    assert v["oneWireSensor4"] == "x.x"
    assert v["vin"] == "24.1 V"
    plain = xml_values((await get(inst, "/state.xml")).text)
    assert plain["oneWireSensor2"] == "41.5"


async def test_custom_state_uses_the_module_names(mock):
    inst = await mock("x410-e")
    v = xml_values((await get(inst, "/customState.xml")).text)
    assert v["doorContact"] == "1" and v["atticTemp"] == "71.6"
    assert "digitalInput4" not in v and v["relay1"] == "0"
    data = (await get(inst, "/customState.json")).json()
    assert data["doorContact"] == "1"


async def test_diagnostics_400(mock):
    inst = await mock("x410-e")
    v = xml_values((await get(inst, "/diagnostics.xml")).text)
    assert v["modelNumber"] == "X-410-E" and v["firmwareRevision"] == "3.06"
    assert set(v) == {
        "modelNumber",
        "firmwareRevision",
        "serialNumber",
        "vin",
        "utcTime",
        "timezoneOffset",
    }
    j = (await get(inst, "/diagnostics.json")).json()
    assert j["modelNumber"] == "X-410-E" and j["minRecRefresh"] == "3"


async def test_missing_page_is_200_with_html(mock):
    inst = await mock("x410-e")
    r = await get(inst, "/nope.xml")
    assert r.status == 200
    assert r.headers["content-type"] == "text/html"
    assert "404" in r.text


async def test_keep_alive_serves_several_requests_on_one_connection(mock):
    import asyncio

    inst = await mock("x410-e")
    reader, writer = await asyncio.open_connection("127.0.0.1", inst.port)
    for _ in range(3):
        writer.write(b"GET /state.json HTTP/1.1\r\n\r\n")
        head = await reader.readuntil(b"\r\n\r\n")
        length = int(
            [l for l in head.split(b"\r\n") if l.lower().startswith(b"content-length")][0].split(
                b":"
            )[1]
        )
        body = await reader.readexactly(length)
        assert json.loads(body)["relay1"] == "0"
    writer.close()


async def test_every_profile_loads_and_serves(mock):
    for path in sorted(PROFILES.glob("*.json")):
        inst = await mock(path.stem)
        r = await get(inst, "/state.xml", read_all=inst.device.api == "original")
        assert "<datavalues>" in r.text, path.stem


def test_all_instances_config_lists_every_profile():
    cfg = json.loads((PROFILES.parent / "instances" / "all.json").read_text())
    ports = [i["port"] for i in cfg["instances"]]
    assert len(ports) == len(set(ports))
    assert {i["profile"] for i in cfg["instances"]} == {p.stem for p in PROFILES.glob("*.json")}
    for i in cfg["instances"]:
        assert load_profile(i["profile"])["api"] in ("400", "numbered", "original")
