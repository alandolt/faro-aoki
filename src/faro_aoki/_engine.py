"""MDA engines for the hardware autofocus: settle waits, Z stacks."""

import logging
import time

from pymmcore_plus.core._sequencing import SequencedEvent
from pymmcore_plus.mda import MDAEngine
from useq import AcquireImage, HardwareAutofocus

logger = logging.getLogger(__name__)


class ZStackFocusEngine(MDAEngine):
    """MDA engine that keeps continuous focus off during a Z stack.

    Upstream switches continuous focus (PFS, ZDC) back on before every frame
    when it was locked at the start of the run. In a Z stack it then holds
    the focus plane against the Z steps, and every plane is the same image.

    In a run with a Z stack (more than one Z plane), when continuous focus
    is locked at the start:

    - it is switched off for the whole run and back on at the end;
    - with an autofocus plan, its one-shot autofocus events find the focus
      (upstream does not switch continuous focus on in between any more);
    - without one, this engine runs a one-shot autofocus itself at each new
      position, before the stack, at the stack's centre Z. The Z found is
      the per-position correction upstream adds to every plane.

    A run without a Z stack, or with continuous focus off at the start,
    runs like upstream.
    """

    def setup_sequence(self, sequence):
        result = super().setup_sequence(sequence)
        zplan = sequence.z_plan
        z_run = zplan is not None and zplan.num_positions() > 1
        self._restore_focus_lock = False
        self._own_af = False
        self._own_af_p = object()
        if z_run and self._af_was_engaged:
            self._af_was_engaged = False
            self._restore_focus_lock = True
            self._own_af = sequence.autofocus_plan is None
            self.mmcore.enableContinuousFocus(False)
            logger.info(
                "Z stack: continuous focus off for the run, one-shot autofocus "
                "at each position."
            )
        return result

    def _own_autofocus(self, event) -> None:
        """Run a one-shot autofocus before the first frame at a new position."""
        if not getattr(self, "_own_af", False):
            return
        if not isinstance(getattr(event, "action", None), (AcquireImage, type(None))):
            return
        p = event.index.get("p")
        if p == self._own_af_p:
            return
        self._own_af_p = p
        # At the stack's centre Z, like useq does for its autofocus events.
        z = event.z_pos
        seq = event.sequence
        if (
            z is not None
            and seq is not None
            and seq.z_plan is not None
            and seq.z_plan.is_relative
            and "z" in event.index
        ):
            z -= list(seq.z_plan)[event.index["z"]]
        af_event = event.model_copy(update={"action": HardwareAutofocus(), "z_pos": z})
        self.setup_event(af_event)
        for _ in self.exec_event(af_event):
            pass

    def setup_event(self, event):
        self._own_autofocus(event)
        super().setup_event(event)

    def teardown_sequence(self, sequence):
        super().teardown_sequence(sequence)
        if getattr(self, "_restore_focus_lock", False):
            self._restore_focus_lock = False
            self.mmcore.enableContinuousFocus(True)


class ZDCSettleMDAEngine(ZStackFocusEngine):
    """MDA engine that waits after each XY move for the ZDC to find focus.

    The ZDC stays on for the whole run, and the MDA widget holds the
    hardware autofocus off by default (``NAPARI_AF_AXES = ()``), so nothing
    else waits for the ZDC before the first frame at a new position.

    The wait starts after the whole event is set up (XY, Z, channel, ...)
    and all devices are idle, so a Z move of the same event is included.
    A device that does not get idle in time is logged; the run goes on.
    In a Z stack the ZDC is off (see ``ZStackFocusEngine``).
    """

    # Seconds to wait after the event setup when the stage moved to a new
    # XY position.
    AF_SETTLE_S = 0.2

    def setup_event(self, event):
        # Same as upstream, but waitForSystem does not abort the run.
        # Upstream skips the XY move when the target did not change; wait
        # only after a real move.
        self._own_autofocus(event)
        core = self.mmcore
        last_xy = getattr(core, "_last_xy_position", {})
        before = last_xy.get(None)
        if isinstance(event, SequencedEvent):
            self.setup_sequenced_event(event)
        else:
            self.setup_single_event(event)
        try:
            core.waitForSystem()
        except Exception:
            logger.exception("Devices not ready after the event setup")
        if self.AF_SETTLE_S > 0 and last_xy.get(None) != before:
            time.sleep(self.AF_SETTLE_S)


class PFSSettleMDAEngine(ZStackFocusEngine):
    """MDA engine that waits for the PFS after each hardware autofocus.

    For a hardware autofocus event, upstream switches the PFS off, runs
    ``fullFocus`` and, if the PFS was on at the start of the run, switches it
    back on just before the next frame. That frame would start while the PFS
    is still locking. Here the PFS is switched back on first (as upstream
    does), then the engine waits ``AF_SETTLE_S`` before the frame. The wait
    also applies when the PFS was off at the start (one-shot autofocus only).
    With ``AF_SETTLE_S = 0`` the engine behaves like upstream. In a Z stack
    the PFS is off (see ``ZStackFocusEngine``).
    """

    # Seconds to wait between a hardware autofocus and the next frame. 0 for
    # now (no wait); set it (e.g. 0.1) to give the PFS time to lock.
    AF_SETTLE_S = 0.0

    def setup_sequence(self, sequence):
        self._af_settle_pending = False
        return super().setup_sequence(sequence)

    def exec_event(self, event):
        action = getattr(event, "action", None)
        if isinstance(action, HardwareAutofocus):
            yield from super().exec_event(event)
            self._af_settle_pending = True
            return
        if getattr(self, "_af_settle_pending", False) and isinstance(
            action, (AcquireImage, type(None))
        ):
            self._af_settle_pending = False
            if self.AF_SETTLE_S > 0:
                # Same condition as upstream, which re-enables it again in
                # super().exec_event (no change when it is already on).
                if self._af_was_engaged and self._af_succeeded:
                    self.mmcore.enableContinuousFocus(True)
                time.sleep(self.AF_SETTLE_S)
        yield from super().exec_event(event)
