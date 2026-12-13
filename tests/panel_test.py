"""Run the real panel and service offscreen. Replace Wayland, shell IPC and file/process I/O."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parents[1]
SHELL = Path(os.environ.get("OMARCHY_PATH") or "/usr/share/omarchy") / "shell"


def prepare(base):
    for name in ("Panel.qml", "Service.qml", "Control.js"):
        shutil.copyfile(SOURCE / name, base / name)
    shutil.copytree(SOURCE / "i18n", base / "i18n")
    shutil.copyfile(SOURCE / "tests/tst_Panel.qml", base / "tst_Panel.qml")
    imports = base / "imports"

    def component(module, name, body, singleton=False):
        folder = imports / module.replace(".", "/")
        folder.mkdir(parents=True, exist_ok=True)
        manifest = folder / "qmldir"
        if not manifest.exists():
            manifest.write_text(f"module {module}\n")
        if not (folder / f"{name}.qml").exists():
            with manifest.open("a") as file:
                file.write(("singleton " if singleton else "") + f"{name} 1.0 {name}.qml\n")
        header = "pragma Singleton\n" if singleton else ""
        (folder / f"{name}.qml").write_text(header + "import QtQuick\n" + body + "\n")

    for module in ("Ui", "Commons"):
        shutil.copytree(SHELL / module, imports / "qs" / module)
    commons = imports / "qs/Commons/qmldir"
    commons.write_text("".join(line for line in commons.read_text().splitlines(True)
                               if not line.startswith(("singleton Audio", "singleton Input", "singleton Ipc", "singleton Untyped"))))
    component("qs.Commons", "ShellIpc", "QtObject { property string target }")
    component("qs.Ui", "KeyboardPanel", """Item {
      id: host
      property Item anchorItem
      property var anchorWindow: null
      property var screen
      property var bar
      property var owner
      property bool open
      property Item focusTarget
      property int contentWidth
      property int contentHeight
      property Component content
      property int cap: 550
      property int widthCap: 402
      readonly property Item loadedContent: loader.item
      readonly property real loadedContentHeight: loader.item ? loader.item.implicitHeight : 0
      function fittedContentWidth(value) { return Math.min(value, widthCap) }
      function fittedContentHeight(value) { return Math.min(value, cap) }
      width: contentWidth
      height: contentHeight
      Loader { id: loader; anchors.fill: parent; active: host.open; sourceComponent: host.content; focus: true }
    }""")
    component("Quickshell", "Quickshell", """QtObject {
      readonly property var screens: []
      function env(name) { return "" }
      function iconPath(name, check) { return "" }
    }""", True)
    component("Quickshell", "DesktopEntries", """QtObject {
      readonly property var applications: ({ values: [] })
      function byId(id) { return null }
    }""", True)
    component("Quickshell.Hyprland", "Hyprland", """QtObject {
      property var focusedMonitor: null
      property var toplevels: ({values: []})
      signal rawEvent(var event)
    }""", True)
    component("Quickshell.Io", "Process", """QtObject {
      property var command
      property QtObject stdout
      property bool running
      signal exited(int code, int status)
      function exec(args) { command = args }
    }""")
    component("Quickshell.Io", "StdioCollector", "QtObject { property bool waitForEnd; property string text; signal streamFinished() }")
    component("Quickshell.Io", "Socket", """QtObject {
      property string path
      property bool connected
      property QtObject parser
      signal error()
      signal connectionStateChanged()
      function write(text) {}
      function flush() {}
    }""")
    component("Quickshell.Io", "SplitParser", "QtObject { property string splitMarker; signal read(string chunk) }")
    component("Quickshell.Io", "FileView", """QtObject {
      property string path
      property bool preload
      property bool blockWrites
      property bool atomicWrites
      property bool blockAllReads
      property bool printErrors
      property bool watchChanges
      signal saved()
      signal loaded()
      signal loadFailed()
      signal saveFailed()
      signal fileChanged()
      function setText(value) {}
      function reload() {}
      function text() {
        if (path.endsWith("/language")) return "en"
        if (!path.includes("/i18n/") || !path.endsWith("/en.json")) return ""
        const xhr = new XMLHttpRequest()
        xhr.open("GET", "file://" + path, false)
        xhr.send()
        return xhr.responseText
      }
    }""")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        prepare(root)
        env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", QML_XHR_ALLOW_FILE_READ="1")
        sys.exit(subprocess.call([sys.argv[1], "-import", root / "imports", "-input", root / "tst_Panel.qml"],
                                 cwd=root, env=env))
