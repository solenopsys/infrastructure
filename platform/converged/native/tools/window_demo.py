#!/usr/bin/env python3
"""Interactive GTK3 desktop host window for the Converged Native UI Engine (Zig + zRun)."""

import ctypes
from pathlib import Path

import gi

gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, GdkPixbuf, Gtk

WIDTH = 640
HEIGHT = 360


def main() -> None:
    lib_path = Path(__file__).resolve().parent.parent / "zig-out" / "lib" / "libconverged_ui.so"
    lib = ctypes.CDLL(str(lib_path))
    lib.converged_init.argtypes = [ctypes.c_uint32, ctypes.c_uint32]
    lib.converged_init.restype = ctypes.c_void_p
    lib.converged_click.argtypes = [ctypes.c_void_p, ctypes.c_int32, ctypes.c_int32]
    lib.converged_click.restype = ctypes.c_uint32
    lib.converged_pixels.argtypes = [ctypes.c_void_p]
    lib.converged_pixels.restype = ctypes.POINTER(ctypes.c_ubyte)
    lib.converged_deinit.argtypes = [ctypes.c_void_p]

    handle = lib.converged_init(WIDTH, HEIGHT)
    if not handle:
        raise SystemExit("failed to initialize converged_ui")

    win = Gtk.Window(title="Converged Native UI (Zig + zRun)")
    win.set_default_size(WIDTH, HEIGHT)
    win.set_resizable(False)

    image = Gtk.Image()

    def refresh() -> None:
        ptr = lib.converged_pixels(handle)
        raw = ctypes.string_at(ptr, WIDTH * HEIGHT * 4)
        # Zig packed Color is 0xRRGGBBAA -> in little-endian memory bytes are [A, B, G, R].
        rgba = bytearray(WIDTH * HEIGHT * 4)
        rgba[0::4] = raw[3::4]
        rgba[1::4] = raw[2::4]
        rgba[2::4] = raw[1::4]
        rgba[3::4] = raw[0::4]
        pb = GdkPixbuf.Pixbuf.new_from_data(
            bytes(rgba),
            GdkPixbuf.Colorspace.RGB,
            True,
            8,
            WIDTH,
            HEIGHT,
            WIDTH * 4,
        )
        image.set_from_pixbuf(pb)

    ev_box = Gtk.EventBox()
    ev_box.add(image)
    ev_box.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)

    def on_click(_widget, event) -> bool:
        if lib.converged_click(handle, int(event.x), int(event.y)):
            refresh()
        return True

    ev_box.connect("button-press-event", on_click)
    win.add(ev_box)

    def on_destroy(_win) -> None:
        lib.converged_deinit(handle)
        Gtk.main_quit()

    win.connect("destroy", on_destroy)
    refresh()
    win.show_all()
    Gtk.main()


if __name__ == "__main__":
    main()
