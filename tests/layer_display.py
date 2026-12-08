"""Pixel and input checks for overlay layer surfaces with explicitly empty regions."""

import sys


def test_layers(d, pointer, agent, *, required=False):
    import gi
    from isolated_display import TESTS, changed, check, fixture_command, fixture_event, until
    try:
        gi.require_version("Gtk4LayerShell", "1.0")
    except ValueError:
        if required:
            raise RuntimeError("The layer test requires Gtk4LayerShell 1.0")
        print("SKIP  Gtk4LayerShell unavailable for the optional overlay checks", flush=True)
        return

    def layer(namespace):
        # For a PyGObject process the layer-shell library must interpose before
        # GTK loads libwayland-client, just as when it is linked into a C app.
        env = {**d.env, "LD_PRELOAD": "libgtk4-layer-shell.so.0"}
        child = d.spawn([sys.executable, str(TESTS / "fixture_layer.py"), namespace], env, namespace, True)
        def mapped():
            check(child.poll() is None, "Layer fixture exited before mapping")
            for output in d.json("layers").values():
                for level in output["levels"].values():
                    for surface in level:
                        if surface["namespace"] == namespace and surface["pid"] == child.pid:
                            return surface
            return None
        item = until(namespace, mapped)
        check(item["x"] == 120 and item["y"] == 76, "Unexpected layer geometry")
        fixture_command(child, "idle")
        return child

    # Pointer lies inside the amber badge. Sample Agent ink below that badge,
    # so a change there is the compositor concealing or revealing the Agent.
    d.cursor(220, 118)
    d.rules(False)
    raw = d.frame()
    patch = (212, 111, 12, 12)
    ink = (72, 163, 300, 40)
    notification = layer("omarchy-notifications")
    check(d.frame().region(patch) == raw.region(patch), "Idle notification fixture is not transparent")
    fixture_command(notification, "toast")
    check(d.frame().region(patch) != raw.region(patch), "Active notification fixture was not painted")
    fixture_command(notification, "idle")
    d.rules()
    check(d.frame().region(ink) == raw.region(ink), "Idle notification strip incorrectly conceals the Agent")
    fixture_command(notification, "toast")
    masked = d.frame().region(ink)
    check(changed(masked, raw.region(ink)) > 1000, "Active notification did not conceal the Agent")
    d.cursor(355, 118)
    check(d.frame().region(ink) == raw.region(ink), "Transparent margin beside an active toast concealed the Agent")
    d.cursor(220, 118)
    check(d.frame().region(ink) == masked, "Moving back onto the toast did not conceal the Agent")
    fixture_command(agent, "B")
    check(d.frame().region(ink) == masked, "Agent content leaked under the active notification")
    fixture_command(notification, "idle")
    shown = d.frame().region(ink)
    d.rules(False)
    check(shown == d.frame().region(ink) and shown != masked, "Returning to idle did not exactly restore the Agent")
    fixture_command(notification, "close")

    osd = layer("org.example.omacy-clickthrough")
    raw = d.frame()
    fixture_command(osd, "clickthrough")
    check(d.frame().region(patch) != raw.region(patch), "Click-through OSD was not visibly painted")
    d.rules()
    hidden = d.frame().region(ink)
    check(changed(hidden, raw.region(ink)) > 1000, "Click-through translucent OSD revealed the Agent underneath")
    fixture_command(pointer, "click")
    fixture_event(agent, "click")
    fixture_command(agent, "A")
    check(d.frame().region(ink) == hidden, "Click or new text under a visible OSD revealed the Agent")
    fixture_command(osd, "close")
    d.rules(ignoredLayers=["openlogi"])
    raw = d.frame().region(ink)
    ring = layer("openlogi-omarchy-actions-ring")
    fixture_command(ring, "toast")
    check(d.frame().region(ink) == raw, "OpenLogi overlay concealed an already visible target")
    d.cursor(100, 470)
    check(d.frame().region(ink) != raw, "Leaving the target did not cover it with OpenLogi open")
    d.cursor(220, 118)
    check(d.frame().region(ink) != raw, "OpenLogi revealed an already covered target")
    fixture_command(ring, "close")
    check(d.frame().region(ink) == raw, "Closing OpenLogi did not restore hover")
    d.rules(ignoredApps=["org.example.omacy.overlay"])
    outside = (417, 172, 80, 34)
    raw = d.frame().region(outside)
    floating, _ = d.app("overlay", "synthetic-exception", 120, 76, 195, 110)
    check(d.frame().region(outside) == raw, "Configured floating app concealed the hovered target")
    fixture_command(floating, "close")
    d.cursor(100, 470)
    d.rules()
    print("PASS  notifications, click-through OSD, Omarchy OpenLogi and floating app exceptions", flush=True)
