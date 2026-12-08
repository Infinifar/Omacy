"""Synthetic GTK Wayland toplevel and native popup for isolated_display.py."""

import ctypes
import sys

import cairo
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("GdkWayland", "4.0")
from gi.repository import Gdk, GdkWayland, GLib, Gtk


role, title = sys.argv[1:]
app_id = "org.omarchy.agent" if role == "agent" else f"org.example.omacy.{role}"
GLib.set_prgname(app_id)
Gtk.init()
css = Gtk.CssProvider()
# GTK requests native blur for the same CSS property as Omarchy's Glassy toggle.
css.load_from_string("""
    window { backdrop-filter: blur(20px); }
    popover.synthetic-popup, popover.synthetic-popup > contents {
        background: transparent; border: 0; padding: 0; box-shadow: none;
    }
""")
Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
loop = GLib.MainLoop()
window = Gtk.Window(title=title)
window.set_decorated(False)
window.set_default_size(540, 260)
area = Gtk.DrawingArea()
area.set_focusable(True)
window.set_child(area)
window.set_focus(area)
pattern = "A"


def paint(widget, ctx, width, height):
    if widget is popup_area:
        ctx.set_operator(cairo.OPERATOR_SOURCE)
        ctx.set_source_rgba(0, 0, 0, 0)
        ctx.paint()
        ctx.set_source_rgb(1, 0, 0.75)
        ctx.rectangle(18, 7, width - 36, height - 14)
        ctx.fill()
        ctx.set_source_rgb(0, 0, 0)
        ctx.move_to(24, 32)
        ctx.set_font_size(22)
        ctx.show_text("MENU " + pattern)
        return
    dark = (0.08, 0.11, 0.16) if pattern == "A" else (0.18, 0.10, 0.13)
    ctx.set_source_rgb(*((0.12, 0.15, 0.17) if role == "editor" else dark))
    ctx.paint()
    ctx.select_font_face("monospace", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_NORMAL)
    ctx.set_font_size(16)
    ctx.set_source_rgb(0.60, 0.76, 0.82)
    ctx.move_to(22, 34)
    ctx.show_text("editor  /  chart.py" if role == "editor" else "agent  /  example.py")
    ctx.set_source_rgb(0.27, 0.34, 0.39)
    ctx.rectangle(20, 48, width - 40, 1)
    ctx.fill()
    lines = (
        ["def chart(samples):", "    points = list(samples)", "    return sorted(points)"]
        if role == "editor"
        else ["def mean(samples):", "    total = sum(samples)", "    return total / len(samples)"]
        if pattern == "A"
        else ["for row in records:", "    values = row.split(',')", "    print(values[0])"]
    )
    ctx.set_font_size(22)
    for index, line in enumerate(lines):
        ctx.set_source_rgb(0.46, 0.53, 0.59)
        ctx.move_to(20, 93 + index * 38)
        ctx.show_text(str(index + 1))
        ctx.set_source_rgb(0.94, 0.82 if index == 1 else 0.92, 0.69 if index == 1 else 0.93)
        ctx.move_to(60, 93 + index * 38)
        ctx.show_text(line)


popup_area = Gtk.DrawingArea()
popup_area.set_content_width(196)
popup_area.set_content_height(56)
popup_area.set_draw_func(paint)
popup = Gtk.Popover()
popup.add_css_class("synthetic-popup")
popup.set_child(popup_area)
popup.set_autohide(False)
popup.set_has_arrow(False)
popup.set_parent(area)
popup.set_position(Gtk.PositionType.BOTTOM)
area.set_draw_func(paint)

click = Gtk.GestureClick()
click.connect("pressed", lambda *_: print("click", flush=True))
area.add_controller(click)
scroll = Gtk.EventControllerScroll.new(Gtk.EventControllerScrollFlags.VERTICAL)
scroll.connect("scroll", lambda *_: print("scroll", flush=True) or True)
area.add_controller(scroll)
keys = Gtk.EventControllerKey()
def key_pressed(_controller, keyval, _keycode, _state):
    if keyval == Gdk.KEY_F24:
        print("key", flush=True)
    return False
keys.connect("key-pressed", key_pressed)
window.add_controller(keys)


def command(_fd, _condition):
    global pattern
    action = sys.stdin.readline().strip()
    if action in ("A", "B"):
        pattern = action
        area.queue_draw()
        popup_area.queue_draw()
    elif action == "popup":
        anchor = Gdk.Rectangle()
        anchor.x, anchor.y = 90, area.get_height() - 2
        anchor.width, anchor.height = 1, 1
        popup.set_pointing_to(anchor)
        popup.popup()
        if not isinstance(popup.get_surface(), Gdk.Popup):
            raise RuntimeError("Fixture did not create a native GdkPopup")
    elif action == "dismiss":
        popup.popdown()
    elif action == "popupregion":
        surface = popup.get_surface()
        x, y = surface.get_position_x(), surface.get_position_y()
        w, h = surface.get_width(), surface.get_height()
        inner = cairo.Region(cairo.RectangleInt(18, 7, w - 36, h - 14))
        surface.set_input_region(inner)
        surface.set_opaque_region(inner)
        surface.get_display().flush()
        print(x, y, w, h, flush=True)
        return GLib.SOURCE_CONTINUE
    elif action == "drag":
        from drag_display import enable_drag_source
        enable_drag_source(area, click)
    elif action in ("subA", "subB", "suboff"):
        # PyGObject exposes the GTK-managed GdkSurface as a PyCapsule.
        pointer = ctypes.pythonapi.PyCapsule_GetPointer
        pointer.argtypes = (ctypes.py_object, ctypes.c_char_p)
        pointer.restype = ctypes.c_void_p
        sub = ctypes.CDLL("/tmp/omacy/subsurface.so").fixture_subsurface
        sub.argtypes = (ctypes.c_void_p, ctypes.c_int)
        if not sub(pointer(window.get_surface().__gpointer__, None), {"subA": 0, "subB": 1, "suboff": -1}[action]):
            raise RuntimeError("Could not attach wl_subsurface fixture")
        area.queue_draw()
    elif action in ("close", ""):
        window.close()
        return GLib.SOURCE_REMOVE
    else:
        raise ValueError(action)
    print(action, flush=True)
    return GLib.SOURCE_CONTINUE


GLib.io_add_watch(sys.stdin.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN | GLib.IO_HUP, command)
window.connect("close-request", lambda *_: loop.quit() or False)
window.realize()
GdkWayland.WaylandToplevel.set_application_id(window.get_surface(), app_id)
window.present()
loop.run()
