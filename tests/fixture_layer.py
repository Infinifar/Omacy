"""One real layer-shell RGBA surface above the fixture's Agent window."""

import sys

import cairo
import gi

gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gtk4LayerShell as Layer

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, GLib, Gtk


Gtk.init()
loop = GLib.MainLoop()
window = Gtk.Window()
area = Gtk.DrawingArea()
window.set_child(area)
window.set_default_size(270, 140)
css = Gtk.CssProvider()
css.load_from_string("window { background: transparent; box-shadow: none; border: 0; }")
Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
Layer.init_for_window(window)
Layer.set_namespace(window, sys.argv[1])
Layer.set_layer(window, Layer.Layer.OVERLAY)
Layer.set_keyboard_mode(window, Layer.KeyboardMode.NONE)
Layer.set_exclusive_zone(window, -1)
for edge, offset in ((Layer.Edge.LEFT, 120), (Layer.Edge.TOP, 76)):
    Layer.set_anchor(window, edge, True)
    Layer.set_margin(window, edge, offset)
state = "idle"
badge = cairo.RectangleInt(30, 20, 160, 62)


def paint(_area, ctx, _width, _height):
    ctx.set_operator(cairo.OPERATOR_SOURCE)
    ctx.set_source_rgba(0, 0, 0, 0)
    ctx.paint()
    if state != "idle":
        ctx.set_source_rgba(0.97, 0.40, 0.10, 0.78)
        ctx.rectangle(badge.x, badge.y, badge.width, badge.height)
        ctx.fill()


def command(_fd, _condition):
    global state
    state = sys.stdin.readline().strip()
    if state in ("close", ""):
        loop.quit()
        return GLib.SOURCE_REMOVE
    if state not in ("idle", "toast", "clickthrough"):
        raise ValueError(state)
    surface = window.get_surface()
    surface.set_input_region(cairo.Region(badge) if state == "toast" else cairo.Region())
    surface.set_opaque_region(cairo.Region())
    area.queue_draw()
    print(state, flush=True)
    return GLib.SOURCE_CONTINUE


area.set_draw_func(paint)
GLib.io_add_watch(sys.stdin.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN | GLib.IO_HUP, command)
window.present()
loop.run()
