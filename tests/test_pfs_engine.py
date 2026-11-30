"""PFSSettleMDAEngine: wait for the PFS after each hardware autofocus."""

import pytest
import useq
from pymmcore_plus import CMMCorePlus

from faro_aoki import _engine
from faro_aoki._engine import PFSSettleMDAEngine


@pytest.fixture
def core():
    core = CMMCorePlus()
    core.loadSystemConfiguration()
    return core


def _run(core, monkeypatch, *, pfs_on, settle=0.1):
    eng = PFSSettleMDAEngine(core)
    eng.AF_SETTLE_S = settle
    core.mda.set_engine(eng)
    calls = []
    monkeypatch.setattr(_engine.time, "sleep", lambda s: calls.append("sleep"))
    snap = core.snapImage
    monkeypatch.setattr(core, "snapImage", lambda: (calls.append("snap"), snap()))
    enable = core.enableContinuousFocus

    def enable_cf(state):
        calls.append(f"cf {state}")
        enable(state)

    monkeypatch.setattr(core, "enableContinuousFocus", enable_cf)
    monkeypatch.setattr(core, "fullFocus", lambda: calls.append("af"))
    monkeypatch.setattr(core, "isContinuousFocusLocked", lambda: pfs_on)
    seq = useq.MDASequence(
        stage_positions=[(0, 0), (100, 100)],
        channels=["DAPI", "FITC"],
        axis_order="pc",
        autofocus_plan=useq.AxesBasedAF(autofocus_device_name="Autofocus", axes=("p",)),
    )
    core.mda.run(seq)
    return calls


def test_waits_after_af_with_pfs_on(core, monkeypatch):
    calls = _run(core, monkeypatch, pfs_on=True)
    one_pos = [
        "cf False",
        "af",
        "cf True",
        "sleep",
        "cf True",
        "snap",
        "cf True",
        "snap",
    ]
    assert calls == one_pos * 2


def test_waits_after_one_shot_af(core, monkeypatch):
    calls = _run(core, monkeypatch, pfs_on=False)
    assert calls == ["cf False", "af", "sleep", "snap", "snap"] * 2


def test_no_wait_is_upstream(core, monkeypatch):
    calls = _run(core, monkeypatch, pfs_on=True, settle=0)
    assert calls == ["cf False", "af", "cf True", "snap", "cf True", "snap"] * 2
