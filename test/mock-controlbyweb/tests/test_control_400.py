import pytest
from conftest import get, tick, xml_values


async def relay(inst, n=1):
    return xml_values((await get(inst, "/state.xml")).text)[f"relay{n}"]


@pytest.mark.parametrize("param", ["relay1", "relay1State"])
async def test_on_off_with_either_parameter(mock, param):
    inst = await mock("x410-e")
    v = xml_values((await get(inst, f"/state.xml?{param}=1")).text)
    assert v["relay1"] == "1"
    await get(inst, f"/state.xml?{param}=0")
    assert await relay(inst) == "0"


async def test_several_commands_in_one_request(mock):
    inst = await mock("x410-e")
    data = (await get(inst, "/state.json?relay1=1&relay3=1")).json()
    assert data["relay1"] == "1" and data["relay3"] == "1" and data["relay2"] == "0"


async def pulse_length(inst, clock, query, limit=10.0):
    await get(inst, query)
    assert await relay(inst) == "1"
    elapsed = 0.0
    while inst.device.values["relay1"] == "1" and elapsed < limit:
        tick(inst, clock, 0.05)
        elapsed += 0.05
    return pytest.approx(elapsed, abs=0.06)


async def test_pulse_uses_the_configured_duration(mock, clock):
    inst = await mock("x410-e")
    assert await pulse_length(inst, clock, "/state.xml?relay1=2") == 1.0


async def test_pulse_time_before_the_command_sets_this_pulse(mock, clock):
    inst = await mock("x410-e")
    assert await pulse_length(inst, clock, "/state.xml?pulseTime1=4&relay1=2") == 4.0
    assert await pulse_length(inst, clock, "/state.xml?relay1=2") == 1.0


async def test_pulse_time_after_the_command_lands_on_the_next_pulse(mock, clock):
    inst = await mock("x410-e")
    assert await pulse_length(inst, clock, "/state.xml?relay1=2&pulseTime1=4") == 1.0
    assert await pulse_length(inst, clock, "/state.xml?relay1=2") == 4.0
    assert await pulse_length(inst, clock, "/state.xml?relay1=2") == 1.0


async def test_old_parameter_form_lags_the_same_way(mock, clock):
    inst = await mock("x410-e")
    assert await pulse_length(inst, clock, "/state.xml?relay1State=2&pulseTime1=4") == 1.0
    assert await pulse_length(inst, clock, "/state.xml?relay1=2") == 4.0


async def test_pulse_time_sent_alone_lands_on_the_next_pulse(mock, clock):
    inst = await mock("x410-e")
    r = await get(inst, "/state.xml?pulseTime1=3")
    assert r.status == 200 and inst.device.values["relay1"] == "0"
    assert await pulse_length(inst, clock, "/state.xml?relay1=2") == 3.0
    assert await pulse_length(inst, clock, "/state.xml?relay1=2") == 1.0


async def test_fractional_pulse_time(mock, clock):
    inst = await mock("x410-e")
    assert await pulse_length(inst, clock, "/state.xml?pulseTime1=1.5&relay1=2") == 1.5


async def test_toggle(mock):
    inst = await mock("x410-e")
    states = []
    for _ in range(3):
        await get(inst, "/state.xml?relay1=5")
        states.append(await relay(inst))
    assert states == ["1", "0", "1"]


async def test_modes_3_and_7_need_newer_firmware(mock, clock):
    old = await mock("x410-e")
    await get(old, "/state.xml?relay1=3")
    assert await relay(old) == "0"
    new = await mock("x401")
    await get(new, "/state.xml?relay1=3")
    assert await relay(new) == "1"
    tick(new, clock, 1.5)
    assert await relay(new) == "0"


async def test_mode_3_does_nothing_when_on(mock, clock):
    inst = await mock("x401")
    await get(inst, "/state.xml?relay1=1")
    await get(inst, "/state.xml?relay1=3")
    tick(inst, clock, 3)
    assert await relay(inst) == "1"


async def test_mode_7_lets_a_pulse_finish_or_turns_off_now(mock, clock):
    inst = await mock("x401")
    await get(inst, "/state.xml?pulseTime1=3&relay1=2")
    await get(inst, "/state.xml?relay1=7")
    tick(inst, clock, 1)
    assert await relay(inst) == "1"
    tick(inst, clock, 2.1)
    assert await relay(inst) == "0"
    await get(inst, "/state.xml?relay1=1")
    await get(inst, "/state.xml?relay1=7")
    assert await relay(inst) == "0"


async def test_custom_state_controls_by_module_name(mock):
    inst = await mock("x401")
    await get(inst, "/customState.xml?gateOpener=1")
    assert await relay(inst) == "1"


async def test_digital_io_registers_counters_on_time(mock):
    inst = await mock("x420")
    await get(inst, "/state.xml?digitalIO1=1")
    assert xml_values((await get(inst, "/state.xml")).text)["digitalIO1"] == "1"
    x401 = await mock("x401")
    await get(x401, "/state.xml?register1=10.5&count1=200&onTime1=5&totalOnTime1=0")
    v = xml_values((await get(x401, "/state.xml")).text)
    assert (v["register1"], v["count1"], v["onTime1"], v["totalOnTime1"]) == (
        "10.5",
        "200",
        "5",
        "0",
    )


async def test_read_only_and_unknown_parameters_are_ignored(mock):
    inst = await mock("x401")
    await get(inst, "/state.xml?digitalInput1=1&frequency1=9&bogus=1&register1=abc")
    v = xml_values((await get(inst, "/state.xml")).text)
    assert v["digitalInput1"] == "0" and v["frequency1"] == "0.00" and v["register1"] == "0"


async def test_digital_io_ignores_the_state_suffix(mock):
    inst = await mock("x420")
    await get(inst, "/state.xml?digitalIO1State=1")
    assert xml_values((await get(inst, "/state.xml")).text)["digitalIO1"] == "0"


async def test_analog_output_write_and_its_name(mock):
    inst = await mock("x417")
    v = xml_values((await get(inst, "/state.xml?analogOutput1=7.25")).text)
    assert v["analogOutput1"] == "7.25" and v["analogOutput2"] == "5.00"
    await get(inst, "/state.xml?analogOutput1=volts")
    assert inst.device.values["analogOutput1"] == "7.25"
    custom = xml_values((await get(inst, "/customState.xml")).text)
    assert custom["damperPosition"] == "5.00" and "analogOutput2" not in custom
