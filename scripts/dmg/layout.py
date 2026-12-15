import sys
from pathlib import Path

from ds_store import DSStore
from mac_alias import Alias

volume = Path(sys.argv[1]).resolve()
background = Alias.for_file(str(volume / ".background.png"))
# Keep the image's file ID but replace the build machine's private mount point.
background.volume.posix_path = "/Volumes/Ody"
background.target.folder_name = "Ody"

with DSStore.open(str(volume / ".DS_Store"), "w+") as store:
    root = store["."]
    root["vSrn"] = ("long", 1)
    root["icvl"] = (b"type", b"icnv")
    root["bwsp"] = {
        "WindowBounds": "{{110, 110}, {800, 427}}",
        "ShowToolbar": False,
        "ShowSidebar": False,
        "ContainerShowSidebar": False,
        "SidebarWidth": 180,
        "ShowStatusBar": False,
        "ShowPathbar": False,
        "ShowTabView": False,
        "PreviewPaneVisibility": False,
    }
    root["icvp"] = {
        "viewOptionsVersion": 1,
        "backgroundType": 2,
        "backgroundImageAlias": background.to_bytes(),
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
        "arrangeBy": "none",
        "iconSize": 126.0,
        "textSize": 16.0,
        "labelOnBottom": True,
        "showIconPreview": False,
        "showItemInfo": False,
    }
    store["Ody.app"]["Iloc"] = (186, 165)
    store["Applications"]["Iloc"] = (614, 165)
