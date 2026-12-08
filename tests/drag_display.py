"""Real GTK/Wayland drag-icon fixture and presented-frame regression."""

import time


def enable_drag_source(area, click):
    from gi.repository import Gdk, GLib, GObject, Gtk

    payload = GObject.Value(str, "synthetic drag data")
    content = Gdk.ContentProvider.new_for_value(payload)
    colors = (bytes((233, 37, 143, 255)), bytes((23, 231, 169, 255)))
    width, height = 72, 48
    pixels = b"".join(colors[(x // 8 + y // 8) % 2] for y in range(height) for x in range(width))
    icon = Gdk.MemoryTexture.new(width, height, Gdk.MemoryFormat.R8G8B8A8, GLib.Bytes.new(pixels), width * 4)
    def start(gesture, *_):
        drag = Gdk.Drag.begin(area.get_native().get_surface(), gesture.get_current_event_device(),
                              content, Gdk.DragAction.COPY, 0, 0)
        if not drag:
            raise RuntimeError("GTK could not start the Wayland drag from the pointer press")
        Gtk.DragIcon.set_from_paintable(drag, icon, 0, 0)
        area.fixture_drag = drag
    click.connect("pressed", start)


def test_drag(d, pointer):
    from isolated_display import changed, check, fixture_command, fixture_event

    d.action("focus({workspace='8'})")
    agent, _ = d.app("agent", "synthetic-drag-agent", 60, 70, 360, 200)
    peer, _ = d.app("agent", "synthetic-drag-peer", 650, 65, 440, 200)
    ordinary, _ = d.app("dragcontrol", "synthetic-drag-editor", 465, 355, 600, 300)
    fixture_command(agent, "drag")
    fixture_command(ordinary, "drag")
    monitor = d.json("monitors")[0]

    def move(x, y):
        fixture_command(pointer, f"move {x} {y} {monitor['width']} {monitor['height']}")

    def begin(child, x, y):
        move(x, y)
        time.sleep(0.05)
        fixture_command(pointer, "down")
        fixture_event(child, "click")
        move(x + 32, y + 3)
        time.sleep(0.09)

    def region(point):
        # Inside GTK's 72x48 drag image, away from the seat cursor/hotspot.
        return (point[0] + 24, point[1] + 15, 36, 22)

    destination, peer_point = (680, 495), (755, 172)
    d.rules(False)
    move(*destination)
    stock_editor = d.frame().region(region(destination))
    move(*peer_point)
    stock_peer = d.frame().region(region(peer_point))
    begin(agent, 140, 160)
    move(*destination)
    raw = d.frame().region(region(destination))
    difference = changed(raw, stock_editor)
    check(difference > 600, f"Native drag preview changed only {difference} presented pixels above the editor")
    d.rules()
    check(d.frame().region(region(destination)) == stock_editor, "Hidden source leaked its drag preview above the editor")
    move(*peer_point)
    check(d.frame().region(region(peer_point)) == stock_peer, "Hovering a second matching target revealed the first target's drag image")
    d.rules(False)
    check(changed(d.frame().region(region(peer_point)), stock_peer) > 600, "Disabled protection failed to restore the live drag")
    move(*destination)
    check(d.frame().region(region(destination)) == raw, "Native preview changed while restoring the original drag")
    fixture_command(pointer, "up")
    d.frame()

    begin(ordinary, 580, 440)
    move(*peer_point)
    control = d.frame().region(region(peer_point))
    difference = changed(control, stock_peer)
    check(difference > 600, f"Ordinary window's native drag changed only {difference} pixels above its destination")
    d.rules()
    check(d.frame().region(region(peer_point)) == control, "Protecting an unrelated source changed an ordinary drag")
    fixture_command(pointer, "up")
    for child in (agent, peer, ordinary):
        fixture_command(child, "close")
    d.action("focus({workspace='1'})")
    print("PASS  native Wayland drag, protected origin over editor/second target, ordinary drag and live restore", flush=True)
