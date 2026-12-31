from conftest import get, tick, xml_values


async def test_webrelay_wireless_state(mock):
    inst = await mock("xw-210-i")
    r = await get(inst, "/state.xml")
    assert not r.text.startswith("<?xml")
    v = xml_values(r.text)
    assert v["input1state"] == "0" and v["relay1state"] == "0" and v["units"] == "F"
    assert v["sensor1"] == "70.1" and v["sensor2"] == "x.x" and v["s1Alrm"] == "0"
    assert v["count1"] == "23" and v["vin"] == "9.577" and int(v["time"]) > 0
    assert "serialNumber" not in v


async def test_webrelay_wireless_has_no_diagnostics_json_or_custom_state(mock):
    inst = await mock("xw-210-i")
    for page in ("/diagnostics.xml", "/state.json", "/customState.xml"):
        r = await get(inst, page)
        assert r.status == 200 and "404" in r.text, page


async def test_numbered_relay_control_and_pulse_time_after_works(mock, clock):
    inst = await mock("xw-210-i")
    await get(inst, "/state.xml?relay1State=1")
    assert xml_values((await get(inst, "/state.xml")).text)["relay1state"] == "1"
    await get(inst, "/state.xml?relay1State=0")
    await get(inst, "/state.xml?relay1State=2&pulseTime1=5")
    tick(inst, clock, 4.9)
    assert inst.device.values["relay1state"] == "1"
    tick(inst, clock, 0.2)
    assert inst.device.values["relay1state"] == "0"
    await get(inst, "/state.xml?relay1State=2")
    tick(inst, clock, 1.55)
    assert inst.device.values["relay1state"] == "0"


async def test_numbered_counter_and_register_writes(mock):
    inst = await mock("xw-210-i")
    await get(inst, "/state.xml?count1=200&register2=1")
    v = xml_values((await get(inst, "/state.xml")).text)
    assert v["count1"] == "200" and v["register2"] == "1"


async def test_no_reply(mock):
    inst = await mock("xw-210-i")
    r = await get(inst, "/state.xml?relay1State=1&noReply=1")
    assert r.status == 200 and r.body == b""
    assert inst.device.values["relay1state"] == "1"


async def test_webrelay_10_humidity_toggle_and_diagnostics_flags(mock):
    inst = await mock("webrelay-10")
    v = xml_values((await get(inst, "/state.xml")).text)
    assert v["sensor2temp"] == "H41.2" and v["extvar0"] == "0.00" and v["hightime1"] == "0.000"
    await get(inst, "/state.xml?relay10State=5")
    assert inst.device.values["relay10state"] == "1"
    d = xml_values((await get(inst, "/diagnostics.xml")).text)
    assert d == {"memoryPowerUpFlag": "1", "devicePowerUpFlag": "1", "powerLossCounter": "1"}
    d = xml_values(
        (await get(inst, "/diagnostics.xml?devicePowerUpFlag=0&powerLossCounter=0")).text
    )
    assert d == {"memoryPowerUpFlag": "1", "devicePowerUpFlag": "0", "powerLossCounter": "0"}


async def test_diagnostics_need_no_password(mock):
    inst = await mock("webrelay-10", password="secret")
    assert (await get(inst, "/diagnostics.xml")).status == 200
    assert (await get(inst, "/state.xml")).status == 401


async def test_original_webrelay_replies_without_headers(mock):
    inst = await mock("webrelay-original")
    r = await get(inst, "/state.xml", read_all=True)
    assert r.status is None
    assert r.raw.startswith(b"<datavalues>\n<relaystate>0</relaystate>")
    full = await get(inst, "/stateFull.xml")
    assert full.status == 200 and xml_values(full.text)["inputstate"] == "0"


async def test_original_webrelay_control(mock, clock):
    inst = await mock("webrelay-original")
    await get(inst, "/state.xml?relayState=1", read_all=True)
    assert inst.device.values["relaystate"] == "1"
    await get(inst, "/state.xml?relayState=5", read_all=True)
    assert inst.device.values["relaystate"] == "0"
    await get(inst, "/state.xml?relayState=2&pulseTime=3", read_all=True)
    tick(inst, clock, 2.9)
    assert inst.device.values["relaystate"] == "1"
    tick(inst, clock, 0.2)
    assert inst.device.values["relaystate"] == "0"
    inst.device.force("totalreboots", 4)
    await get(inst, "/stateFull.xml?totalReboots=0")
    assert inst.device.values["totalreboots"] == "0"


async def test_original_no_reply_sends_nothing(mock):
    inst = await mock("webrelay-original")
    r = await get(inst, "/state.xml?relayState=1&noReply=1", read_all=True)
    assert r.raw == b""
    assert inst.device.values["relaystate"] == "1"


async def test_quad_replies_without_headers_and_takes_each_relay(mock, clock):
    inst = await mock("webrelay-quad")
    r = await get(inst, "/state.xml?relay3State=1", read_all=True)
    assert r.status is None and xml_values(r.text)["relay3state"] == "1"
    full = await get(inst, "/stateFull.xml")
    assert full.status == 200
    assert xml_values(full.text) == {
        "relay1state": "0",
        "relay2state": "0",
        "relay3state": "1",
        "relay4state": "0",
    }
    await get(inst, "/state.xml?relay2State=2&pulseTime2=5", read_all=True)
    tick(inst, clock, 4.9)
    assert inst.device.values["relay2state"] == "1"
    tick(inst, clock, 0.2)
    assert inst.device.values["relay2state"] == "0"
