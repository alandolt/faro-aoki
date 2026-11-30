"""ZDCSettleMDAEngine: wait for the ZDC after an XY move, after Z is set."""

import pytest
import useq
from pymmcore_plus import CMMCorePlus

from faro_aoki import _engine
from faro_aoki._engine import ZDCSettleMDAEngine


@pytest.fixture
def engine(monkeypatch):
    core = CMMCorePlus()
    core.loadSystemConfiguration()
    eng = ZDCSettleMDAEngine(core)
    core.mda.set_engine(eng)
    calls = []
    monkeypatch.setattr(core, "setZPosition", lambda z: calls.append(("z", z)))
    monkeypatch.setattr(_engine.time, "sleep", lambda s: calls.append(("sleep", s)))
    eng.setup_sequence(useq.MDASequence())
    return eng, calls


def test_waits_after_z_on_xy_move(engine):
    eng, calls = engine
    eng.setup_event(useq.MDAEvent(x_pos=100, y_pos=50, z_pos=3))
    assert calls == [("z", 3), ("sleep", eng.AF_SETTLE_S)]


def test_no_wait_without_xy_move(engine):
    eng, calls = engine
    eng.setup_event(useq.MDAEvent(x_pos=100, y_pos=50))
    calls.clear()
    eng.setup_event(useq.MDAEvent(x_pos=100, y_pos=50, z_pos=4))
    eng.setup_event(useq.MDAEvent())
    assert calls == [("z", 4)]


def test_device_timeout_is_logged(engine, monkeypatch, caplog):
    eng, calls = engine

    def timeout():
        raise RuntimeError("Wait for device timed out")

    monkeypatch.setattr(eng.mmcore, "waitForSystem", timeout)
    eng.setup_event(useq.MDAEvent(x_pos=7, y_pos=8))
    assert calls == [("sleep", eng.AF_SETTLE_S)]
    assert "Devices not ready" in caplog.text
