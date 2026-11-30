"""MDA engines that wait for the hardware autofocus to settle."""

import logging
import time

from pymmcore_plus.core._sequencing import SequencedEvent
from pymmcore_plus.mda import MDAEngine
from useq import AcquireImage, HardwareAutofocus

logger = logging.getLogger(__name__)


class ZDCSettleMDAEngine(MDAEngine):
    """MDA engine that waits after each XY move for the ZDC to find focus.

    The ZDC stays on for the whole run, and the MDA widget holds the
    hardware autofocus off by default (``NAPARI_AF_AXES = ()``), so nothing
    else waits for the ZDC before the first frame at a new position.

    The wait starts after the whole event is set up (XY, Z, channel, ...)
    and all devices are idle, so a Z move of the same event is included.
    A device that does not get idle in time is logged; the run goes on.
    """

    # Seconds to wait after the event setup when the stage moved to a new
    # XY position.
    AF_SETTLE_S = 0.2

    def setup_event(self, event):
        # Same as upstream, but waitForSystem does not abort the run.
        # Upstream skips the XY move when the target did not change; wait
        # only after a real move.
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


class PFSSettleMDAEngine(MDAEngine):
    """MDA engine that waits for the PFS after each hardware autofocus.

    For a hardware autofocus event, upstream switches the PFS off, runs
    ``fullFocus`` and, if the PFS was on at the start of the run, switches it
    back on just before the next frame. That frame would start while the PFS
    is still locking. Here the PFS is switched back on first (as upstream
    does), then the engine waits ``AF_SETTLE_S`` before the frame. The wait
    also applies when the PFS was off at the start (one-shot autofocus only).
    With ``AF_SETTLE_S = 0`` the engine behaves like upstream.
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
