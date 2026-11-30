"""MDA engine for the Olympus IX83 scopes with a continuous ZDC."""

import logging
import time

from pymmcore_plus.core._sequencing import SequencedEvent
from pymmcore_plus.mda import MDAEngine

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
