"""ZStackFocusEngine: continuous focus stays off during a Z stack."""

import pytest
import useq
from pymmcore_plus import CMMCorePlus

from faro_aoki import _engine
from faro_aoki._engine import PFSSettleMDAEngine, ZDCSettleMDAEngine

ZPLAN = {"range": 2, "step": 1}  # 3 planes


@pytest.fixture
def core():
    core = CMMCorePlus()
    core.loadSystemConfiguration()
    return core


def _run(core, monkeypatch, engine_cls, *, locked, af_axes=None, z_plan=ZPLAN):
    eng = engine_cls(core)
    core.mda.set_engine(eng)
    calls = []
    monkeypatch.setattr(_engine.time, "sleep", lambda s: None)
    snap = core.snapImage

    def fake_snap():
        calls.append(f"snap z={core.getZPosition():.0f}")
        snap()

    monkeypatch.setattr(core, "snapImage", fake_snap)
    enable = core.enableContinuousFocus

    def enable_cf(state):
        calls.append(f"cf {state}")
        enable(state)

    def full_focus():
        # The focus at position p is 10 * (p + 1).
        x = core.getXPosition()
        core.setZPosition(10.0 * (1 + int(x > 50)))
        calls.append("af")

    monkeypatch.setattr(core, "enableContinuousFocus", enable_cf)
    monkeypatch.setattr(core, "fullFocus", full_focus)
    monkeypatch.setattr(core, "isContinuousFocusLocked", lambda: locked)
    kwargs = {}
    if af_axes:
        kwargs["autofocus_plan"] = useq.AxesBasedAF(
            autofocus_device_name="Autofocus", axes=af_axes
        )
    if z_plan:
        kwargs["z_plan"] = z_plan
    seq = useq.MDASequence(
        stage_positions=[(0, 0, 0), (100, 100, 0)], axis_order="pz", **kwargs
    )
    core.mda.run(seq)
    return calls


@pytest.mark.parametrize("engine_cls", [PFSSettleMDAEngine, ZDCSettleMDAEngine])
def test_own_af_per_position_without_af_plan(core, monkeypatch, engine_cls):
    calls = _run(core, monkeypatch, engine_cls, locked=True)
    assert calls == [
        "cf False",
        "cf False", "af", "snap z=9", "snap z=10", "snap z=11",
        "cf False", "af", "snap z=19", "snap z=20", "snap z=21",
        "cf True",
    ]  # fmt: skip


@pytest.mark.parametrize("engine_cls", [PFSSettleMDAEngine, ZDCSettleMDAEngine])
def test_af_plan_without_relock(core, monkeypatch, engine_cls):
    calls = _run(core, monkeypatch, engine_cls, locked=True, af_axes=("p",))
    assert calls == [
        "cf False",
        "cf False", "af", "snap z=9", "snap z=10", "snap z=11",
        "cf False", "af", "snap z=19", "snap z=20", "snap z=21",
        "cf True",
    ]  # fmt: skip


def test_unlocked_runs_like_upstream(core, monkeypatch):
    calls = _run(core, monkeypatch, PFSSettleMDAEngine, locked=False)
    assert calls == [f"snap z={z}" for z in (-1, 0, 1, -1, 0, 1)]


def test_no_z_stack_runs_like_upstream(core, monkeypatch):
    calls = _run(
        core, monkeypatch, PFSSettleMDAEngine, locked=True, af_axes=("p",), z_plan=None
    )
    assert calls == ["cf False", "af", "cf True", "snap z=10"] * 1 + [
        "cf False",
        "af",
        "cf True",
        "snap z=20",
    ]
