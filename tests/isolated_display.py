#!/usr/bin/env python3
"""Test Omacy on an isolated, real GPU-backed Wayland desktop. Run with --help."""

import argparse
import contextlib
import json
import os
from pathlib import Path
import re
import select
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time


TESTS = Path(__file__).resolve().parent
ROOT = Path("/tmp/omacy")
RUN = ROOT / "run"
TARGET = "org.omarchy.agent"
TINT = "#586074"
HYPR_CONFIG = """
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
hl.monitor({ output = "OMACY-2", mode = "1280x720@60", position = "auto-right", scale = 1.25 })
hl.config({
    misc = { disable_hyprland_logo = true, disable_splash_rendering = true, disable_watchdog_warning = true,
             background_color = 0xff25313b },
    ecosystem = { no_donation_nag = true, no_update_news = true },
    xwayland = { enabled = false },
    input = { follow_mouse = 2 },
    cursor = { no_warps = true, warp_on_change_workspace = 0 },
    animations = { enabled = false },
    general = { border_size = 0, gaps_in = 0, gaps_out = 0 },
    decoration = { rounding = 0, shadow = { enabled = false },
                   blur = { enabled = true, size = 4, passes = 2,
                            noise = 0, brightness = 0.75, contrast = 1 } },
})
hl.window_rule({ match = { class = ".*" }, float = true, opacity = "0.75 0.75" })
"""


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def until(description, query, timeout=8):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        result = query()
        if result:
            return result
        time.sleep(0.04)
    raise RuntimeError("Timed out waiting for " + description)


def run(args, env, **options):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            env=env, timeout=12, **options)
    if result.returncode:
        raise RuntimeError(f"{args[0]} exited {result.returncode}: {result.stderr.decode(errors='replace')[-1200:]}")
    return result.stdout


class Frame:
    def __init__(self, ppm):
        header = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\n", ppm)
        check(header, "grim did not return an RGB PPM")
        self.width, self.height = map(int, header.groups())
        self.pixels = ppm[header.end():]
        check(len(self.pixels) == 3 * self.width * self.height, "Truncated frame")

    def region(self, box):
        x, y, width, height = box
        check(x >= 0 and y >= 0 and x + width <= self.width and y + height <= self.height,
              f"Off-screen comparison {box} in {self.width}x{self.height}")
        return b"".join(self.pixels[(row * self.width + x) * 3:(row * self.width + x + width) * 3]
                        for row in range(y, y + height))


class Desktop:
    def __init__(self, stack):
        self.stack = stack
        self.env = dict(os.environ)
        self.env["WAYLAND_DISPLAY"] = ""
        self.seq = 0

    def spawn(self, args, env, name, interactive=False):
        log = self.stack.enter_context((ROOT / (name + ".log")).open("wb"))
        child = subprocess.Popen(args, env=env, stdin=subprocess.PIPE if interactive else subprocess.DEVNULL,
                                 stdout=subprocess.PIPE if interactive else log, stderr=log, start_new_session=True)
        def stop():
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
                try:
                    child.wait(2)
                except subprocess.TimeoutExpired:
                    os.killpg(child.pid, signal.SIGKILL)
                    child.wait()
        self.stack.callback(stop)
        return child

    def start(self):
        check(Path(self.env["XDG_RUNTIME_DIR"]) == RUN and not list(RUN.iterdir()),
              "Test requires a fresh private runtime directory")
        check(not list(Path("/dev/dri").glob("card*")), "A physical KMS device is exposed")
        (ROOT / "rc.xml").write_text(
            "<labwc_config><core><decoration>client</decoration></core><theme>"
            "<maximizedDecoration>none</maximizedDecoration></theme><windowRules>"
            '<windowRule identifier="*"><action name="ToggleFullscreen"/></windowRule>'
            "</windowRules></labwc_config>")
        (ROOT / "autostart").write_text("")
        self.parent = self.spawn(["/omacy-labwc", "-C", str(ROOT)], {
            **self.env, "LD_LIBRARY_PATH": "/omacy-parent-lib", "WLR_BACKENDS": "headless",
            "WLR_HEADLESS_OUTPUTS": "1", "WLR_RENDERER": "gles2",
            "WLR_RENDER_DRM_DEVICE": self.env["OMACY_RENDER_NODE"], "LABWC_UPDATE_ACTIVATION_ENV": "0",
        }, "labwc")
        def parent_socket():
            check(self.parent.poll() is None, "labwc stopped")
            return next((p for p in RUN.glob("wayland-*") if p.is_socket()), None)
        parent = until("private labwc socket", parent_socket)
        self.parent_env = {**self.env, "WAYLAND_DISPLAY": str(parent)}
        config = ROOT / "hyprland.lua"
        config.write_text(HYPR_CONFIG)
        self.hypr = self.spawn(["Hyprland", "-c", str(config)], self.parent_env, "hyprland")

        def instance():
            check(self.hypr.poll() is None, "nested Hyprland stopped")
            for lock in RUN.glob("hypr/*/hyprland.lock"):
                lines = lock.read_text().splitlines()
                if len(lines) != 2 or lines[0] != str(self.hypr.pid):
                    continue
                if not re.fullmatch(r"wayland-\d+", lines[1]):
                    raise RuntimeError("Unexpected socket name in test instance lock")
                wayland = RUN / lines[1]
                if wayland != parent and wayland.is_socket() and (lock.parent / ".socket.sock").is_socket():
                    return lock.parent, wayland
            return None
        self.instance, self.wayland = until("new Hyprland PID, signature and socket", instance)
        self.env.update(HYPRLAND_INSTANCE_SIGNATURE=self.instance.name, WAYLAND_DISPLAY=str(self.wayland))
        monitors = until("nested output", lambda: self.json("monitors"))
        check(len(monitors) == 1 and monitors[0]["hardwareDetails"]["backend"] == "wayland",
              f"Unexpected output backend: {monitors}")
        errors = self.json("configerrors")
        check(not any(errors), f"Invalid isolated Hyprland configuration: {errors}")
        self.output = monitors[0]["name"]

    def ctl(self, *args):
        return run(["hyprctl", "-i", self.instance.name, *args], self.env).decode().strip()

    def json(self, cmd):
        return json.loads(self.ctl("-j", cmd))

    def action(self, code):
        reply = self.ctl("dispatch", "hl.dsp." + code)
        check(reply == "ok" or '"ok":true' in reply.replace(" ", ""), f"{code}: {reply}")

    def cursor(self, x, y):
        self.action(f"cursor.move({{x={x},y={y}}})")
        pos = self.json("cursorpos")
        check((pos["x"], pos["y"]) == (x, y), f"Unexpected pointer position {pos}")

    def app(self, role, title, x, y, width=540, height=260):
        child = self.spawn([sys.executable, str(TESTS / "fixture.py"), role, title], self.env, title, True)
        def mapped():
            check(child.poll() is None, f"Fixture {title} exited")
            return next((w for w in self.json("clients") if w["pid"] == child.pid and w["mapped"]), None)
        win = until("mapped " + title, mapped)
        check(win["class"] == (TARGET if role == "agent" else f"org.example.omacy.{role}"),
              f"Unexpected synthetic app ID {win['class']}")
        address = win["address"]
        self.action(f"window.resize({{window='address:{address}',x={width},y={height}}})")
        self.move(address, x, y)
        return child, address

    def move(self, address, x, y):
        self.action(f"window.move({{window='address:{address}',x={x},y={y}}})")

    def pixels(self, output=None):
        # HEADLESS-1 is the parent output actually presenting nested Hyprland's frames.
        env = self.env if output else self.parent_env
        return Frame(run(["grim", "-s", "1", "-o", output or "HEADLESS-1", "-t", "ppm", "-"], env))

    def frame(self, output=None):
        time.sleep(0.14)
        return self.pixels(output)

    def connect(self):
        path = self.instance / ".omacy.sock"
        until("Omacy control socket", path.is_socket)
        sock = self.stack.enter_context(socket.socket(socket.AF_UNIX, socket.SOCK_STREAM))
        sock.settimeout(3)
        sock.connect(str(path))
        return self.stack.enter_context(sock.makefile("rwb", buffering=0)), sock

    def rules(self, enabled=True, classes=(TARGET,), effect=None, keep_visible=False, **settings):
        self.seq += 1
        data = dict(v=1, seq=self.seq, enabled=enabled, classes=classes, tint=TINT)
        if effect is not None:
            data["privacyEffect"] = effect
        if keep_visible:
            data["revealDuringIme"] = True
        data.update(settings)
        self.stream.write(json.dumps(data).encode() + b"\n")
        ack = json.loads(self.stream.readline())
        check(ack.get("seq") == self.seq and ack.get("ok") is True and
              ack.get("enabled") is enabled and ack.get("count") == (len(classes) if enabled else 0), f"Unexpected ACK {ack}")


def fixture_line(child, description):
    ready, _, _ = select.select([child.stdout], [], [], 3)
    check(ready, "Fixture did not report " + description)
    return child.stdout.readline().decode().strip()


def fixture_event(child, expected):
    line = fixture_line(child, expected)
    check(line == expected, f"Fixture reported {line!r}, expected {expected!r}")


def fixture_command(child, command):
    child.stdin.write((command + "\n").encode())
    child.stdin.flush()
    if command != "close":
        fixture_event(child, command)


def changed(a, b):
    check(len(a) == len(b), "Mismatched comparison regions")
    return sum(a[i:i+3] != b[i:i+3] for i in range(0, len(a), 3))


def tiled_windows(d):
    d.action("focus({workspace='7'})")
    target, target_id = d.app("agent", "synthetic-tiled", 50, 50)
    editor, editor_id = d.app("editor", "synthetic-tiled-editor", 650, 50)
    for address in (target_id, editor_id):
        d.action(f"window.float({{window='address:{address}',action='off'}})")
    clients = {w["address"]: w for w in d.json("clients")}
    def interior(address):
        w = clients[address]
        check(not w["floating"] and w["workspace"]["id"] == 7, "Window did not enter the tiled layout")
        x, y = w["at"]
        width, height = w["size"]
        return (x + 8, y + 8, width - 16, height - 16)
    agent_box, editor_box = interior(target_id), interior(editor_id)
    ax, ay = agent_box[:2]
    ex, ey = editor_box[:2]
    d.cursor(ex + 95, ey + 85)
    d.rules(False)
    off = d.frame()
    d.rules()
    hidden = d.frame()
    check(changed(hidden.region(agent_box), off.region(agent_box)) > 20000 and
          hidden.region(editor_box) == off.region(editor_box), "Tiled agent/editor failed on one frame")
    fixture_command(target, "B")
    check(d.frame().region(agent_box) == hidden.region(agent_box), "Tiled target leaked new contents")
    d.cursor(ax + 95, ay + 85)
    revealed = d.frame()
    d.rules(False)
    check(d.frame().region(agent_box) == revealed.region(agent_box) and
          changed(hidden.region(agent_box), revealed.region(agent_box)) > 20000, "Tiled reveal did not restore content")
    d.rules()
    fixture_command(target, "close")
    fixture_command(editor, "close")
    d.action("focus({workspace='1'})")
    print("PASS  true dwindle tiled agent and editor, same-frame hiding and exact reveal", flush=True)


def minimize(d, address, region, covered):
    if not shutil.which("omarchy-hyprland-window-minimize"):
        print("SKIP  Omarchy minimize command unavailable", flush=True)
        return
    run(["omarchy-hyprland-window-minimize", address], {**d.env, "OMARCHY_PATH": "/usr/share/omarchy"})
    def client():
        return next(w for w in d.json("clients") if w["address"] == address)
    w = client()
    check(w["workspace"]["name"] == "special:minimized" and "omarchy-minimized-from-1" in w["tags"],
          "Omarchy minimize command did not park and tag the window")
    parked = d.frame().region(region)
    check(parked != covered, "Minimized window left a visible mask")
    # Replay Dock.qml's compositor requests; the real dock UI is outside this test.
    target = f"window='address:{address}'"
    d.action(f"window.set_prop({{prop='no_anim',value='1',{target}}})")
    d.action(f"window.move({{workspace='1',{target}}})")
    d.action(f"focus({{{target}}})")
    d.action(f"window.alter_zorder({{mode='top',{target}}})")
    d.action(f"window.set_prop({{prop='no_anim',value='unset',{target}}})")
    check(client()["workspace"]["id"] == 1 and d.frame().region(region) == covered,
          "Returning the minimized window did not restore its mask")
    print("PASS  installed Omarchy minimize command and dock restoration requests", flush=True)


def close_with_animation(d, child, region, raw, matte, empty):
    animation = """
        hl.config({animations={enabled=true}})
        hl.animation({leaf='windowsOut',enabled=true,speed=8,bezier='linear',style='popin 100%'})
        hl.animation({leaf='fadeOut',enabled=true,speed=8,bezier='linear'})
    """
    check(d.ctl("eval", animation) == "ok", "Could not enable close animation")
    width = region[2]
    # Compare neighbouring red-channel pixels where a real glyph makes a sharp
    # edge and both the reference matte and the empty desktop are locally flat.
    edges = [i for i in range(3, len(raw), 3) if (i // 3) % width
             and abs(raw[i] - raw[i-3]) > 80
             and matte[i] == matte[i-3] and empty[i] == empty[i-3]]
    check(len(edges) > 100, "Close-animation fixture has insufficient glyph edges")
    fixture_command(child, "close")
    start = time.monotonic()
    sampled = 0
    peak = 0
    while time.monotonic() - start < 0.9:
        pixels = d.pixels().region(region)
        peak = max(peak, max(abs(pixels[i] - pixels[i-3]) for i in edges))
        sampled += 1
    check(sampled >= 5 and peak <= 3, f"Close samples={sampled}, peak original edge contrast={peak}")
    print(f"PASS  animated close, {sampled} presented-output samples over 0.9 s; "
          f"peak contrast {peak}/255 across {len(edges):,} source-glyph edges", flush=True)


def follow_mouse(d, pointer, agent, agent_id, editor, editor_id, region, raw):
    monitor = d.json("monitors")[0]
    def motion(x, y):
        # Hyprland starts a fresh motion-distance accumulator after 500 ms
        # idle. Real pointing devices send multiple samples on the way in.
        for px, py in ((x-12, y-8), (x, y)):
            fixture_command(pointer, f"move {px} {py} {monitor['width']} {monitor['height']}")
        pos = d.json("cursorpos")
        check(abs(pos["x"]-x) <= 1 and abs(pos["y"]-y) <= 1, f"Real pointer motion ended at {pos}")
    def focused(address):
        return d.json("activewindow").get("address") == address
    check(d.ctl("eval", "hl.config({input={follow_mouse=1}})") == "ok", "Could not set focus-follows-mouse")
    d.rules(False)
    motion(120, 490)
    until("stock focus on the editor", lambda: focused(editor_id))
    motion(160, 130)
    until("stock focus on the agent", lambda: focused(agent_id))
    d.rules()
    motion(120, 490)
    until("ordinary focus-follows-mouse on the editor", lambda: focused(editor_id))
    motion(160, 130)
    revealed = d.frame().region(region)
    check(revealed == raw, f"follow_mouse=1: revealed target differs at {changed(revealed, raw)} pixels")
    check(focused(editor_id), "follow_mouse=1: entering the protected agent stole keyboard focus from the editor")
    run(["wtype", "-k", "F24"], d.env)
    fixture_event(editor, "key")
    fixture_command(pointer, "click")
    fixture_event(agent, "click")
    until("click-to-focus the protected agent", lambda: focused(agent_id))
    motion(120, 490)
    until("untreated editor hover", lambda: focused(editor_id))
    d.rules(False)
    motion(160, 130)
    until("restored stock focus after disabling", lambda: focused(agent_id))
    check(d.ctl("eval", "hl.config({input={follow_mouse=2}})") == "ok", "Could not restore focus mode")
    d.cursor(100, 470)
    d.rules()
    print("PASS  follow_mouse=1 real motion, target-only focus suppression, normal click and stock behavior after disable", flush=True)


def keyboard_hidden_cursor(d, pointer, agent, agent_id, region, raw):
    d.action(f"focus({{window='address:{agent_id}'}})")
    hidden = d.frame().region(region)
    check(hidden != raw, "Keyboard focus alone revealed the target")
    check(d.ctl("eval", "hl.config({cursor={hide_on_key_press=true}})") == "ok",
          "Could not enable Omarchy's hide-on-key-press setting")
    d.cursor(160, 130)
    check(d.frame().region(region) == raw, "A stationary cursor did not stay revealed before typing")
    position = d.json("cursorpos")
    run(["wtype", "-k", "F24"], d.env)
    fixture_event(agent, "key")
    check(d.json("cursorpos") == position, "Typing unexpectedly moved the pointer")
    check(d.frame().region(region) == hidden, "Hyprland hid the cursor on a key press, but the window stayed revealed")
    fixture_command(agent, "B")
    check(d.frame().region(region) == hidden, "Redrawing during typing exposed the window")
    fixture_command(agent, "A")
    d.rules(keep_visible=True)
    check(d.json("cursorpos") == position and d.frame().region(region) == raw,
          "Enabling the setting did not reveal the window under the hidden pointer")
    run(["wtype", "-k", "F24"], d.env)
    fixture_event(agent, "key")
    check(d.frame().region(region) == raw, "Typing with the setting enabled concealed the window")
    d.cursor(100, 470)
    run(["wtype", "-k", "F24"], d.env)
    fixture_event(agent, "key")
    check(d.frame().region(region) == hidden, "Typing while pointed outside revealed the window")
    d.rules()
    monitor = d.json("monitors")[0]
    fixture_command(pointer, f"move 180 150 {monitor['width']} {monitor['height']}")
    check(d.frame().region(region) == raw, "Real mouse motion did not reveal the target again")

    check(d.ctl("eval", "hl.config({cursor={hide_on_key_press=false}})") == "ok",
          "Could not restore hide-on-key-press setting")
    run(["wtype", "-k", "F24"], d.env)
    fixture_event(agent, "key")
    check(d.frame().region(region) == raw, "Typing concealed the window while the cursor stayed visible")
    d.cursor(100, 470)
    print("PASS  cursor hidden by typing, stationary visible hover, redrawing and pointer motion", flush=True)


def privacy_effects(d, agent, region, raw_a, raw_b):
    theme = d.frame().region(region)
    d.rules(effect="frosted")
    frosted = d.frame().region(region)
    check(changed(theme, frosted) > 10000, "Changing the effect did not repaint the idle window")
    fixture_command(agent, "B")
    frosted_b = d.frame().region(region)
    check(changed(frosted, frosted_b) > 10000, "Frosted mode ignored the large change in window colors")
    for original, concealed in ((raw_a, frosted), (raw_b, frosted_b)):
        edges = [i for i in range(3, len(original), 3) if (i // 3) % region[2]
                 and abs(original[i] - original[i-3]) > 80]
        check(len(edges) > 100 and max(abs(concealed[i] - concealed[i-3]) for i in edges) <= 4,
              "Frosted output retained sharp glyph edges")
    d.cursor(160, 130)
    check(d.frame().region(region) == raw_b, "Hover did not restore the original frosted target")
    d.cursor(100, 470)
    check(d.frame().region(region) == frosted_b, "Moving away did not restore the frosted effect")
    d.rules(effect="window-blur")
    window_blur = d.frame().region(region)
    check(changed(window_blur, frosted_b) > 10000, "Window blur looks identical to frosted glass")
    d.rules(effect="window-blur", blurStrength=62)
    medium_blur = d.frame().region(region)
    d.rules(effect="window-blur", blurStrength=52)
    light_blur = d.frame().region(region)
    check(changed(light_blur, medium_blur) > 1000 and changed(medium_blur, window_blur) > 1000,
          "The three window blur strengths did not produce distinct output")
    edges = [i for i in range(3, len(raw_b), 3) if (i // 3) % region[2]
             and abs(raw_b[i] - raw_b[i-3]) > 80]
    for blurred in (window_blur, medium_blur, light_blur):
        check(max(abs(blurred[i] - blurred[i-3]) for i in edges) <= 4, "Window blur retained sharp glyph edges")
    d.rules(effect="window-blur")
    fixture_command(agent, "A")
    check(changed(d.frame().region(region), window_blur) > 10000, "Window blur ignored changes to source colors")
    d.cursor(160, 130)
    check(d.frame().region(region) == raw_a, "Hover did not restore the source after window blur")
    d.cursor(100, 470)
    d.rules(effect="theme")
    check(d.frame().region(region) == theme, "Switching to the theme background retained the source image")
    fixture_command(agent, "A")
    print("PASS  idle effect changes, distinct frosted and window blur, glyph edges and exact hover restoration", flush=True)


def popup_margin(d, agent, editor_id):
    d.move(editor_id, 35, 304)
    d.action(f"window.alter_zorder({{window='address:{editor_id}',mode='bottom'}})")
    d.cursor(160, 130)
    bare = d.frame()
    fixture_command(agent, "popup")
    d.frame()
    agent.stdin.write(b"popupregion\n")
    agent.stdin.flush()
    x, y, w, h = map(int, fixture_line(agent, "native popup geometry").split())
    x += 52
    y += 48
    right, middle = x + w - 5, y + h // 2
    check(308 < middle < 564 and 35 < right < 575, "Popup margin must be above the non-target editor")
    sample = (right, middle, 2, 2)
    ink = (97, 125, 230, 60)
    check(d.frame().region(sample) == bare.region(sample), "The visible fixture popup does not have a transparent margin")
    d.cursor(right, middle)
    edge = d.frame()
    check(edge.region(ink) != bare.region(ink), "Transparent non-input popup margin wrongly revealed its owner")
    d.cursor(x + w // 2, middle)
    check(d.frame().region(ink) == bare.region(ink), "Interactive popup interior did not reveal its owner")
    fixture_command(agent, "dismiss")
    d.move(editor_id, 52, 390)
    print("PASS  explicit native popup input region, transparent margin above editor and interactive interior", flush=True)


def subsurface(d, agent):
    sub_box = (407, 161, 114, 58)
    d.cursor(160, 130)
    fixture_command(agent, "subA")
    child_a = d.frame().region(sub_box)
    fixture_command(agent, "subB")
    child_b = d.frame().region(sub_box)
    check(changed(child_a, child_b) > 5500, "Native client subsurface did not display distinct buffers")
    d.cursor(100, 470)
    covered_child = d.frame().region(sub_box)
    fixture_command(agent, "subA")
    check(d.frame().region(sub_box) == covered_child and covered_child != child_a,
          "A native client subsurface leaked its attached buffer")
    d.cursor(430, 180)
    check(d.frame().region(sub_box) == child_a, "Pointer over a client subsurface did not reveal its owner")
    fixture_command(agent, "suboff")
    print("PASS  native wl_subsurface texture buffers, privacy and owner hover", flush=True)


def cache_pixels(d, first, second, one, a, b):
    fixture_command(second, "B")
    for effect in ("frosted", "window-blur"):
        d.rules(effect=effect, blurStrength=52)
        before = d.frame()
        overlay, overlay_id = d.app("overlay", "cache-overlay", 92, 90, 100, 64)
        for pattern in ("B", "A", "B"):
            fixture_command(overlay, pattern)
            check(d.frame().region(b) == before.region(b), "Other window's grid changed during overlay redraw")
        d.move(overlay_id, 710, 405)
        check(d.frame().region(a) == before.region(a), "Removing overlay did not restore the same grid")
        d.cursor(160, 130)
        fixture_command(first, "B")
        d.frame()
        d.cursor(100, 470)
        updated = d.frame()
        check(changed(updated.region(a), before.region(a)) > 10000 and updated.region(b) == before.region(b),
              "Source change did not update just its own grid")
        fixture_command(first, "A")
        d.action(f"window.resize({{window='address:{one}',x=464,y=250}})")
        d.frame()
        d.action(f"window.resize({{window='address:{one}',x=540,y=260}})")
        d.move(one, 52, 48)
        check(d.frame().region(a) == before.region(a), "Resizing left stale grid pixels")
        fixture_command(overlay, "close")
    fixture_command(second, "A")
    d.rules()
    print("PASS  independent grids, overlay repaint, source updates and resize", flush=True)


def install_renderer(d, sample, raw):
    # ROOT and HOME belong to the private Bubblewrap namespace.
    check(Path(d.env["HOME"]) == ROOT / "home", "Installer test requires a disposable home")
    module = Path(d.env["HOME"]) / ".local/lib/omacy/omacy.so"
    previous = module.with_name("omacy.previous.so")
    command = [sys.executable, "-I", str(ROOT / "source/install.py")]

    def install(*args, success=True):
        result = subprocess.run([*command, *args], env=d.env, timeout=240,
                                stderr=None if success else subprocess.PIPE, text=True)
        if success:
            result.check_returncode()
        else:
            check(result.returncode != 0 and "plugin load failed" in result.stderr,
                  f"Incorrect response to a rejected load: {result.stderr}")
        check(any(p["name"] == "Omacy" for p in json.loads(d.ctl("-j", "plugin", "list"))), "Plugin missing")
        d.stream, connection = d.connect()
        d.rules(effect="window-blur")
        check(changed(d.frame().region(sample), raw) > 10000, "Renderer is loaded but masking failed")
        d.stream.close()
        connection.close()
        d.frame()

    install()
    check(not previous.exists(), "First install left a false backup")
    # A harmless ELF trailer distinguishes a previous build even with the same sources.
    check(d.ctl("plugin", "unload", str(module)) == "ok", "Could not unload fresh build")
    older = (ROOT / "omacy.so").read_bytes() + b"previous"
    staged = ROOT / "older.so"
    staged.write_bytes(older)
    staged.replace(module)
    check(d.ctl("plugin", "load", str(module)) == "ok", "Could not load previous build")
    install()
    check(previous.read_bytes() == older and module.read_bytes() != older, "Upgrade did not keep the previous build")
    install("--rollback")
    check(module.read_bytes() == older and previous.read_bytes() != older, "Rollback did not restore previous file")
    previous.write_bytes(b"invalid renderer")
    install("--rollback", success=False)
    check(module.read_bytes() == older, "Rejected load did not restore the running file")
    print("PASS  first install, hot upgrade, rollback and automatic recovery with live masking", flush=True)


def test_display(d, fixture_only, case):
    if not fixture_only:
        pointer = d.spawn([str(ROOT / "pointer"), str(d.wayland)], d.env, "pointer", True)
        fixture_event(pointer, "ready")
        # A pointer-only seat has no Wayland keyboard focus, and Hyprland takes
        # a different fallback path unconditionally when keyboardFocus is null.
        keyboard = d.spawn(["wtype", "-s", "3600000"], d.env, "keyboard")
        until("virtual keyboard", lambda: keyboard.poll() is None and "\tKeyboard at " in d.ctl("devices"))
    first, one = d.app("agent", "synthetic-one", 52, 48)
    second, two = d.app("agent", "synthetic-two", 684, 48)
    editor_child, editor = d.app("editor", "synthetic-editor", 52, 390)
    a = (58, 54, 522, 244)
    b = (690, 54, 522, 244)
    e = (58, 396, 522, 244)
    d.cursor(100, 470)
    d.action(f"focus({{window='address:{editor}'}})")
    baseline = d.frame()
    inside = d.pixels(d.output)
    check(baseline.region(a) == inside.region(a), "Nested capture and presented output coordinates differ")
    fixture_command(first, "B")
    raw_b = d.frame().region(a)
    raw_a = baseline.region(a)
    contrast = changed(raw_a, raw_b)
    check(contrast > 10000, f"Fixture change affected only {contrast} presented pixels")
    fixture_command(first, "A")
    check(d.frame().region(a) == raw_a, "Synthetic fixture is not deterministic")
    print(f"PASS  real headless output; shown patterns differ at {contrast:,} pixels", flush=True)
    if fixture_only:
        return

    if case == "install":
        install_renderer(d, a, raw_a)
        return
    check(d.ctl("plugin", "load", str(ROOT / "omacy.so")) == "ok", "Hyprland could not load module")
    d.stream, connection = d.connect()
    d.rules()
    if case in ("all", "cache"):
        cache_pixels(d, first, second, one, a, b)
        d.action(f"focus({{window='address:{editor}'}})")
        if case == "cache":
            return
    if case == "layer":
        from layer_display import test_layers
        test_layers(d, pointer, first, required=True)
        return
    if case == "drag":
        from drag_display import test_drag
        test_drag(d, pointer)
        return
    if case == "focus":
        follow_mouse(d, pointer, first, one, editor_child, editor, a, raw_a)
        return
    if case == "typing":
        keyboard_hidden_cursor(d, pointer, first, one, a, raw_a)
        return
    if case == "effects":
        privacy_effects(d, first, a, raw_a, raw_b)
        return
    if case == "popup":
        popup_margin(d, first, editor)
        return
    if case == "subsurface":
        subsurface(d, first)
        return
    privacy_effects(d, first, a, raw_a, raw_b)
    keyboard_hidden_cursor(d, pointer, first, one, a, raw_a)
    d.action(f"focus({{window='address:{editor}'}})")
    covered = d.frame()
    hidden_a, hidden_b = covered.region(a), covered.region(b)
    check(changed(raw_a, hidden_a) > 10000 and changed(baseline.region(b), hidden_b) > 10000,
          "Background targets still display their original pixels")
    check(covered.region(e) == baseline.region(e), "Non-target editor changed")
    fixture_command(first, "B")
    fixture_command(second, "B")
    fixed = d.frame()
    check(fixed.region(a) == hidden_a and fixed.region(b) == hidden_b, "Content leaked through a hidden target")
    check(d.json("activewindow")["address"] == editor, "Protecting background windows stole keyboard focus")
    d.cursor(160, 130)
    revealed = d.frame()
    check(revealed.region(a) == raw_b and revealed.region(b) == hidden_b, "Hover did not restore exactly one target")
    time.sleep(0.45)
    check(d.pixels().region(a) == raw_b, "Stationary hover failed")
    check(d.json("activewindow")["address"] == editor, "Hover stole keyboard focus")
    d.action(f"focus({{window='address:{two}'}})")
    check(d.frame().region(a) == raw_b and d.pixels().region(b) == hidden_b, "Keyboard focus changed privacy")
    (ROOT / "preview.png").write_bytes(run(["grim", "-c", "-o", d.output, "-t", "png", "-"], d.env))
    print("PASS  hidden A/B identical, revealed B byte-identical to disabled B; editor, keyboard focus and stationary hover", flush=True)
    for event in ("click", "scroll"):
        fixture_command(pointer, event)
        fixture_event(first, event)
    print("PASS  Wayland click and scroll reached the revealed fixture", flush=True)

    # Move a translucent non-target over and away from a stationary pointer.
    floating, overlay = d.app("overlay", "synthetic-overlay", 680, 390, 260, 140)
    d.cursor(160, 130)
    check(d.frame().region(a) == raw_b, "Hover did not survive mapping an unrelated window")
    d.move(overlay, 110, 95)
    obscured = d.frame()
    outside = (400, 170, 150, 80)
    overlap = (125, 110, 190, 90)
    check(obscured.region(outside) == covered.region(outside), "Stationary pointer still reveals the covered window")
    check(obscured.region(overlap) != covered.region(overlap), "Foreground float disappeared")
    fixture_command(first, "A")
    check(d.frame().region(overlap) == obscured.region(overlap), "Text changed through the translucent float")
    d.move(overlay, 680, 390)
    check(d.frame().region(a) == raw_a, "Moving the float away did not reveal the window")
    d.cursor(100, 470)
    d.move(overlay, 110, 95)
    d.action(f"window.alter_zorder({{window='address:{overlay}',mode='bottom'}})")
    backdrop_a = d.frame().region(overlap)
    fixture_command(floating, "B")
    backdrop_b = d.frame().region(overlap)
    check(changed(backdrop_a, backdrop_b) > 500, "The synthetic Glassy backdrop did not affect the matte")
    fixture_command(first, "B")
    check(d.frame().region(overlap) == backdrop_b, "Source text entered the frosted backdrop")
    fixture_command(first, "A")
    fixture_command(floating, "close")
    print("PASS  translucent float, stationary pointer; frosted pixels respond to the backdrop and ignore target contents", flush=True)

    # The frosted main window still uses the theme background for popups and child surfaces.
    d.rules(effect="frosted")
    # GTK maps this native XDG popup outside the bounds of its toplevel.
    popup_box = (55, 310, 290, 74)
    d.cursor(160, 130)
    empty = d.frame().region(popup_box)
    fixture_command(first, "popup")
    popup = d.frame().region(popup_box)
    check(changed(empty, popup) > 1500, "Native popup was not visible outside the parent")
    d.cursor(95, 470)
    popup_hidden = d.frame().region(popup_box)
    fixture_command(first, "B")
    check(d.frame().region(popup_box) == popup_hidden and popup_hidden != popup,
          "Hidden native popup retained synthetic content")
    d.cursor(160, 330)
    check(d.frame().region(a) == raw_b, "Pointer on native popup did not reveal its owner")
    fixture_command(first, "dismiss")
    fixture_command(first, "A")
    print("PASS  native XDG popup outside toplevel is covered; hovering it reveals its owner", flush=True)

    popup_margin(d, first, editor)
    subsurface(d, first)
    d.rules()
    follow_mouse(d, pointer, first, one, editor_child, editor, a, raw_a)
    from layer_display import test_layers
    test_layers(d, pointer, first)
    from drag_display import test_drag
    test_drag(d, pointer)
    tiled_windows(d)
    d.cursor(100, 470)
    minimize(d, one, a, hidden_a)
    d.cursor(160, 130)
    d.action("focus({workspace='3'})")
    empty_workspace = d.frame()
    check(empty_workspace.region(a) != raw_a, "Previous workspace content remains visible")
    d.action("focus({workspace='1'})")
    check(d.frame().region(a) == raw_a, "Workspace return lost stationary hover")
    d.cursor(100, 470)
    d.rules(classes=())
    check(d.frame().region(a) == raw_a, "Empty class list retained a mask")
    d.rules()
    check(d.frame().region(a) == hidden_a, "Re-enabling rules failed")
    d.rules(False)
    check(d.frame().region(a) == raw_a, "Disabled mask left residue")
    print("PASS  workspace switch/return, empty list and disable restore pixels", flush=True)

    # The second virtual output is a separate framebuffer at fractional scale.
    check(d.ctl("output", "create", "headless", "OMACY-2") == "ok", "Could not create fractional-scale output")
    def second_monitor():
        return next((m for m in d.json("monitors") if m["name"] == "OMACY-2"), None)
    mon = until("second virtual output", second_monitor)
    check(mon["scale"] == 1.25 and mon["hardwareDetails"]["backend"] == "headless", "Expected fractional headless output")
    d.action(f"window.move({{monitor='OMACY-2',window='address:{two}',follow=false}})")
    d.move(two, mon["x"] + 40, mon["y"] + 45)
    def geometry():
        win = next(w for w in d.json("clients") if w["address"] == two)
        return win if win["monitor"] == mon["id"] else None
    win = until("window on second output", geometry)
    x, y = win["at"]
    box = (x - mon["x"] + 8, y - mon["y"] + 8, win["size"][0] - 16, win["size"][1] - 16)
    shown = d.frame("OMACY-2").region(box)
    d.rules()
    here = d.frame("OMACY-2").region(box)
    check(changed(shown, here) > 5000, "Second output target was not masked")
    fixture_command(second, "A")
    check(d.frame("OMACY-2").region(box) == here, "Mixed-scale mask leaks pixels")
    d.cursor(x + 110, y + 85)
    visible = d.frame("OMACY-2").region(box)
    d.rules(False)
    check(d.frame("OMACY-2").region(box) == visible and changed(visible, here) > 5000,
          "Mixed-scale hover differs from disabled appearance")
    print("PASS  simultaneous 1.0x/1.25x outputs, target move, hide and reveal", flush=True)

    d.cursor(100, 470)
    other_raw = d.frame("OMACY-2").region(box)
    d.rules()
    check(d.frame().region(a) == hidden_a, "First output was not protected after monitor switch")
    d.stream.close()
    connection.close()
    check(d.frame().region(a) == raw_a, "Disconnecting did not release protection")
    after_disconnect = d.frame("OMACY-2").region(box)
    check(after_disconnect == other_raw, f"Disconnect left {changed(after_disconnect, other_raw)} mismatched pixels on second output")
    d.stream, _ = d.connect()
    d.rules()
    check(d.frame().region(a) == hidden_a, "Reconnect did not restore protection")
    close_with_animation(d, first, a, raw_a, hidden_a, empty_workspace.region(a))
    until("closed protected window", lambda: all(w["address"] != one for w in d.json("clients")))
    check(d.frame().region(a) == empty_workspace.region(a), "Closed window left a mask or content behind")
    check(d.ctl("plugin", "unload", str(ROOT / "omacy.so")) == "ok", "Could not unload module")
    restored = d.frame("OMACY-2").region(box)
    check(restored == other_raw, f"Unloading left {changed(restored, other_raw)} mismatched pixels on second output")
    print("PASS  controller disconnect, reconnect, closed-window cleanup and native module unload", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--module", type=Path, help="built omacy.so")
    parser.add_argument("--case", choices=("all", "focus", "typing", "effects", "popup", "subsurface", "drag", "layer", "cache", "install"), default="all", help="run all scenarios or a focused regression")
    parser.add_argument("--labwc", default="labwc", help="labwc binary (tested with 0.20.3)")
    parser.add_argument("--render-node", type=Path, default=Path("/dev/dri/renderD128"))
    parser.add_argument("--pointer-protocol", type=Path, default=Path("/usr/share/wlr-protocols/unstable/wlr-virtual-pointer-unstable-v1.xml"))
    parser.add_argument("--preview", type=Path, help="write a synthetic screenshot after success (new file)")
    parser.add_argument("--fixtures-only", action="store_true", help="only check compositor, capture and fixture setup")
    parser.add_argument("--inside", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.inside:
        with contextlib.ExitStack() as stack:
            display = Desktop(stack)
            display.start()
            test_display(display, args.fixtures_only, args.case)
        return
    if not args.fixtures_only and (not args.module or not args.module.is_file()):
        parser.error("supply a built module with --module")
    labwc = shutil.which(args.labwc)
    if not labwc:
        parser.error("labwc executable required")
    render = args.render_node.resolve(strict=True)
    if not re.fullmatch(r"renderD\d+", render.name) or not render.is_char_device():
        parser.error("--render-node must be a DRM render node")
    if args.preview and (args.preview.exists() or args.fixtures_only or args.case != "all"):
        parser.error("preview must be a new file and requires the full module test")
    if args.fixtures_only and args.case != "all":
        parser.error("--case requires a module")
    with tempfile.TemporaryDirectory(prefix="omacy-display-") as directory:
        temp = Path(directory)
        for folder in ("run", "home", "config", "cache", "data", "state", "empty"):
            (temp / folder).mkdir(mode=0o700)
        if args.case == "install":
            source = temp / "source"
            shutil.copytree(TESTS.parent / "native", source / "native")
            for name in ("CMakeLists.txt", "install.py"):
                shutil.copyfile(TESTS.parent / name, source / name)
        if not args.fixtures_only:
            shutil.copyfile(args.module, temp / "omacy.so")
            protocol = args.pointer_protocol.resolve(strict=True)
            subprocess.run(["wayland-scanner", "client-header", protocol, temp / "virtual-pointer.h"], check=True)
            subprocess.run(["wayland-scanner", "private-code", protocol, temp / "virtual-pointer.c"], check=True)
            flags = shlex.split(subprocess.check_output(["pkg-config", "--cflags", "--libs", "wayland-client"], text=True))
            subprocess.run(["cc", "-Wall", "-Wextra", "-I", temp, TESTS / "fixture_pointer.c",
                            temp / "virtual-pointer.c", "-o", temp / "pointer", *flags], check=True)
            gtk = shlex.split(subprocess.check_output(["pkg-config", "--cflags", "--libs", "gtk4-wayland"], text=True))
            subprocess.run(["cc", "-Wall", "-Wextra", "-shared", "-fPIC", TESTS / "fixture_subsurface.c",
                            "-o", temp / "subsurface.so", *gtk, *flags], check=True)
        private = {
            "PATH": "/usr/bin:/bin", "LANG": "C.UTF-8", "HOME": str(ROOT / "home"),
            "OMACY_RENDER_NODE": str(Path("/dev/dri") / render.name),
            "XDG_RUNTIME_DIR": str(RUN), "XDG_CONFIG_HOME": str(ROOT / "config"),
            "XDG_DATA_HOME": str(ROOT / "data"), "XDG_CACHE_HOME": str(ROOT / "cache"),
            "XDG_STATE_HOME": str(ROOT / "state"), "XDG_CONFIG_DIRS": str(ROOT / "empty"),
            "DBUS_SESSION_BUS_ADDRESS": "unix:path=/tmp/omacy/no-session-bus",
            "DBUS_SYSTEM_BUS_ADDRESS": "unix:path=/tmp/omacy/no-system-bus",
            "GSETTINGS_BACKEND": "memory", "GDK_BACKEND": "wayland", "GSK_RENDERER": "cairo",
            "GTK_A11Y": "none", "LIBSEAT_BACKEND": "seatd", "SEATD_SOCK": "/tmp/no-seatd",
            "AQ_DRM_DEVICES": "/dev/no-kms", "HYPRLAND_NO_SD_VARS": "1",
            "HYPRLAND_NO_SD_NOTIFY": "1", "HYPRLAND_NO_SD_TARGET": "1", "HYPRLAND_NO_CRASHREPORTER": "1",
        }
        command = ["bwrap", "--die-with-parent", "--new-session", "--unshare-pid", "--unshare-net",
                   "--ro-bind", "/usr", "/usr", "--ro-bind", "/etc", "/etc", "--ro-bind", "/sys", "/sys",
                   "--symlink", "usr/bin", "/bin", "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib", "/lib64",
                   "--dev", "/dev", "--dir", "/dev/dri", "--dev-bind", render, private["OMACY_RENDER_NODE"],
                   "--proc", "/proc", "--dir", "/run", "--tmpfs", "/tmp", "--bind", temp, ROOT,
                   "--ro-bind", TESTS, "/tests", "--ro-bind", labwc, "/omacy-labwc", "--ro-bind",
                   Path(labwc).resolve().parents[1] / "lib", "/omacy-parent-lib", "--chdir", ROOT,
                   "/usr/bin/python3", "-B", "-u", "/tests/isolated_display.py", "--inside", "--case", args.case]
        if args.fixtures_only:
            command.append("--fixtures-only")
        status = subprocess.run(command, env=private).returncode
        if status:
            for log in temp.glob("*.log"):
                lines = log.read_text(errors="replace").strip().splitlines()
                if lines:
                    print(f"{log.name}: " + "\n".join(lines[-4:]), file=sys.stderr)
            raise SystemExit(status)
        if args.preview:
            with args.preview.open("xb") as dest:
                dest.write((temp / "preview.png").read_bytes())


if __name__ == "__main__":
    main()
