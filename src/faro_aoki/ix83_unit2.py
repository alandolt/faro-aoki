"""Olympus IX83 (IX83-弐号機, "unit no. 2") with a Teledyne PVCAM camera.

Hardware: Olympus IX83 stand (turrets, filter wheels, shutters, ZDC, XY
stage), Lumencor Spectra X light engine, Teledyne PVCAM camera (Sigma).

The Spectra is the core shutter for every fluorescence channel; the two
Olympus epi shutters stay open (the ``System/Startup`` preset opens them).

The PVCAM adapter hands out each snapped frame only once. Run the GUI
through ``faro-napari ix83_unit2``, which installs faro's snap cache. Plain
napari-micromanager reads every snap twice and shows "Camera image buffer
read failed" on the second read.
"""

import logging
import time
from importlib.resources import files

import pymmcore_plus
from pymmcore_plus.mda import MDAEngine

from faro.microscope.pymmcore import (
    ContinuousFocusControl,
    PropertyToggle,
    PyMMCoreMicroscope,
)
from faro_aoki._config import load_system_configuration

logger = logging.getLogger(__name__)

# Halogen lamp of the transmitted light path (DIA2).
DIALAMP = "TransmittedIllumination 2"


class IX83Unit2MDAEngine(MDAEngine):
    """MDA engine that stops live view before the run.

    The PVCAM adapter hands out each snapped frame only once. With live view
    still running when the first snap fires, napari-micromanager reads the
    frame first and the engine's ``getImage`` raises "Camera image buffer
    read failed". faro's Controller stops live itself; doing it here also
    covers napari-micromanager's MDA widget and bare ``mmc.mda.run()``.

    Not gated on ``isSequenceRunning()``: napari-micromanager can hold a live
    timer while the stream is already stopped, and the emitted
    ``sequenceAcquisitionStopped`` is what clears that timer.
    """

    # Seconds to wait after the stage arrives at a new XY position, so the
    # continuous ZDC can find focus before the first frame there. The MDA
    # widget's hardware autofocus is hidden (HIDE_AUTOFOCUS), so nothing
    # else waits for the ZDC.
    AF_SETTLE_S = 0.2

    def setup_sequence(self, sequence):
        try:
            self.mmcore.stopSequenceAcquisition()
        except Exception:
            logger.exception("Failed to stop live acquisition before MDA")
        return super().setup_sequence(sequence)

    def _set_event_xy_position(self, event):
        # Upstream skips the move when the target did not change; wait only
        # after a real move.
        core = self.mmcore
        last_xy = getattr(core, "_last_xy_position", {})
        before = last_xy.get(None)
        super()._set_event_xy_position(event)
        if self.AF_SETTLE_S > 0 and last_xy.get(None) != before:
            core.waitForDevice(core.getXYStageDevice())
            time.sleep(self.AF_SETTLE_S)


class IX83Unit2(PyMMCoreMicroscope):
    MICROMANAGER_PATH = "C:\\Program Files\\Micro-Manager-2.0_api75"
    MICROMANAGER_CONFIG = str(files("faro_aoki") / "configs" / "IX83Unit2.cfg")
    CHANNEL_GROUP = "Channel"
    # Toolbar buttons of the pertzlab pymmcore-widgets build in faro-napari
    # (see PyMMCoreMicroscope.NAPARI_WIDGETS).
    NAPARI_WIDGETS = ["Stage Map"]

    # Brightness (0-255) that the "Lamp on" check box of the faro-napari dock
    # sets when first ticked; later ticks restore the brightness at the last
    # untick (100 is about 5.5 V on the halogen).
    LAMP_ON_BRIGHTNESS = 120

    # The "Illumination Control" dock of faro-napari, top to bottom (see
    # PyMMCoreMicroscope.NAPARI_CONTROLS for the entry types). The ZDC is the
    # "Autofocus" device (on/off: its ZDCEnabled property). The cfg has no
    # Core,AutoFocus line; Micro-Manager gives the core's autofocus role to
    # that device when the cfg is loaded. There is no Objective group; set
    # the objective in napari-micromanager and the condenser DIC prism here.
    # The Channel presets also set the polarizer (2-In for Trans_DIC*, 1-Out
    # for the rest).
    NAPARI_CONTROLS = [
        "Light",
        ("Spectra", "Violet_Level", "Violet (UV)"),
        ("Spectra", "Blue_Level", "Blue"),
        ("Spectra", "Cyan_Level", "Cyan"),
        ("Spectra", "Teal_Level", "Teal"),
        ("Spectra", "Green_Level", "Green"),
        ("Spectra", "Red_Level", "Red"),
        (DIALAMP, "Brightness", "Halogen"),
        PropertyToggle(DIALAMP, "Brightness", LAMP_ON_BRIGHTNESS, "Lamp on"),
        "Transmitted path",
        ("Condenser turret", "Label", "Condenser"),
        ("Polarizer", "Label", "Polarizer"),
        "Filters",
        ("Dichroic 1", "Label", "Dichroic 1"),
        ("Dichroic 2", "Label", "Dichroic 2"),
        ("Filter Wheel 1", "Label", "Excitation Filter Wheel"),
        ("Filter Wheel 2", "Label", "Emission Filter Wheel"),
        "Camera",
        ("Camera-1", "Binning", "Binning"),
        "Autofocus",
        ContinuousFocusControl("ZDC"),
        ("Autofocus", "LowerLimit", "ZDC lower limit"),
        ("Autofocus", "UpperLimit", "ZDC upper limit"),
        ("AutofocusDrive", "Offset", "ZDC offset"),
    ]
    USE_AUTOFOCUS_EVENT = False
    # Keep the ZDC on for the whole run instead of the MDA widget's hardware
    # autofocus: by default no autofocus axis and no Z per position (the ZDC
    # sets Z). "Expert settings" in the MDA widget shows them.
    NAPARI_AF_AXES = ()
    NAPARI_INCLUDE_Z = False
    NAPARI_INCLUDE_Z_TEXT = "Include Z (uncheck if AF is on)"
    USE_ONLY_PFS = False

    # Channel preset -> (device, property) that sets the excitation power.
    # A PowerChannel whose config is missing here raises in resolve_power()
    # instead of silently dropping the requested power.
    #
    # Derived from the cfg: each fluorescence preset enables one Spectra LED
    # (<Color>_Enable = 1), and that LED's <Color>_Level (0-99) sets the
    # power. Comments give the emission filter (Filter Wheel 2).
    #
    # The Trans_* presets (transmitted light) are left out on purpose: the
    # halogen is set to one Brightness (0-255) at the start of the experiment
    # (Halogen slider in faro-napari, or mmc.setProperty(DIALAMP, "Brightness",
    # ...)) and stays there. BF and DIC differ by exposure time, not lamp
    # power, so the lamp is never changed per frame. A Trans_* channel given a
    # power raises in resolve_power(). The IX83 adapter has no lamp on/off;
    # System/Startup sets Brightness 0, so epi-only experiments stay dark.
    #
    # The cfg presets store no power on purpose: give every fluorescence
    # channel a power. Without one, the LED keeps the level last set (99
    # after the Spectra powers on).
    POWER_PROPERTIES = {
        # em 445/40
        "BFP": ("Spectra", "Violet_Level"),
        "BFP_glass": ("Spectra", "Violet_Level"),
        # em 483/32
        "CFP": ("Spectra", "Blue_Level"),
        "CFP_glass": ("Spectra", "Blue_Level"),
        "CFP_Di02": ("Spectra", "Blue_Level"),
        # em 520/28
        "405ex_520em": ("Spectra", "Violet_Level"),
        "BFP_pHluorin2": ("Spectra", "Violet_Level"),
        "BFP_pHluorin2_glass": ("Spectra", "Violet_Level"),
        "FRET": ("Spectra", "Blue_Level"),
        "FRET_glass": ("Spectra", "Blue_Level"),
        "FRET_Di02": ("Spectra", "Blue_Level"),
        "GFP": ("Spectra", "Cyan_Level"),
        "GFP_glass": ("Spectra", "Cyan_Level"),
        "GFP_QUEEN": ("Spectra", "Violet_Level"),
        "GFP_QUEEN_glass": ("Spectra", "Violet_Level"),
        "YFP": ("Spectra", "Green_Level"),
        # em 563/9
        "GFP_KO_FRET_glass": ("Spectra", "Cyan_Level"),
        "KO": ("Spectra", "Green_Level"),
        "KO_glass": ("Spectra", "Green_Level"),
        # em 641/75
        "GFPex_RFPem": ("Spectra", "Cyan_Level"),
        "RFP": ("Spectra", "Green_Level"),
        "RFP_glass": ("Spectra", "Green_Level"),
        # em 664 long-pass
        "iRFP": ("Spectra", "Red_Level"),
        "iRFP_glass": ("Spectra", "Red_Level"),
        "iRFP_Di02": ("Spectra", "Red_Level"),
        "Photoconversion_UV": ("Spectra", "Violet_Level"),
    }
    # Camera-1 Binning property ("1x1" or "2x2"), set at startup.
    BINNING = "2x2"
    # Camera-1 ClearMode, set at startup. Pre-Exposure clears the sensor
    # before every frame, so no dark signal builds up between time-lapse
    # frames. It costs a short clear per frame, which only matters for fast
    # streaming. Matched to the allowed values without regard to case.
    CLEAR_MODE = "Pre-Exposure"
    # ROI applied as-is after binning, no centering recomputation. Off by
    # default (full sensor); set SET_ROI_REQUIRED and the ROI_* values, in
    # binned pixels, to crop.
    ROI_X = 0
    ROI_Y = 0
    ROI_WIDTH: int | None = None
    ROI_HEIGHT: int | None = None
    SET_ROI_REQUIRED = False

    def __init__(
        self,
        micromanager_path: str | None = None,
        config: str | None = None,
    ):
        super().__init__()
        # By hand, else MICROMANAGER_PATH, else the class's folder
        # (PyMMCoreMicroscope.micromanager_dir).
        self.micromanager_path = self.micromanager_dir(micromanager_path)
        self.micromanager_config = config or self.MICROMANAGER_CONFIG
        pymmcore_plus.use_micromanager(self.micromanager_path)
        self.mmc = pymmcore_plus.CMMCorePlus(self.micromanager_path)
        self.init_scope()

    def init_scope(self):
        """Load the config, apply startup, binning and ROI, set the channel group."""
        load_system_configuration(self.mmc, self.micromanager_config)
        self.mmc.setConfig("System", "Startup")
        # Pin camera binning before set_roi(): MM camera drivers reset
        # the ROI on a binning change, so binning must come first.
        self.mmc.setProperty("Camera-1", "Binning", self.BINNING)
        self.set_clear_mode()
        if self.SET_ROI_REQUIRED:
            self.set_roi()
        self.mmc.setChannelGroup(self.CHANNEL_GROUP)
        self.engine = IX83Unit2MDAEngine(self.mmc)
        self.mmc.mda.set_engine(self.engine)

    def set_clear_mode(self):
        """Set Camera-1 ClearMode to CLEAR_MODE; warn if it is not allowed."""
        try:
            allowed = self.mmc.getAllowedPropertyValues("Camera-1", "ClearMode")
        except Exception:
            logger.warning("Camera-1 has no ClearMode property")
            return
        for value in allowed:
            if value.lower() == self.CLEAR_MODE.lower():
                self.mmc.setProperty("Camera-1", "ClearMode", value)
                return
        logger.warning(
            "ClearMode %r not in the allowed values %s", self.CLEAR_MODE, allowed
        )

    def set_roi(self):
        """Apply the class's ROI_* settings as-is (after binning is set)."""
        if self.ROI_WIDTH is None or self.ROI_HEIGHT is None:
            raise ValueError(
                f"{type(self).__name__}.SET_ROI_REQUIRED is True but "
                "ROI_WIDTH/ROI_HEIGHT are not set."
            )
        self.mmc.clearROI()
        self.mmc.setROI(self.ROI_X, self.ROI_Y, self.ROI_WIDTH, self.ROI_HEIGHT)

    def post_experiment(self):
        pass
