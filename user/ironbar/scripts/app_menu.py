#!/usr/bin/env python3
"""Persistent Gruvbox-dark-hard GTK4 layer-shell app menu with instant SIGUSR1 toggle."""

import ctypes
import os
from pathlib import Path
import shlex
import signal
import sys

# libgtk4-layer-shell must be loaded before libwayland-client (imported via Gtk)
ctypes.CDLL("libgtk4-layer-shell.so")

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gio", "2.0")
gi.require_version("GLib", "2.0")
gi.require_version("Gtk", "4.0")
gi.require_version("Gtk4LayerShell", "1.0")
gi.require_version("Pango", "1.0")

from gi.repository import Gdk, Gio, GLib, Gtk, Gtk4LayerShell, Pango

from _cache import CACHE_DIR

PID_FILE = CACHE_DIR / "app_menu.pid"

# Ordered XDG category definitions: (display_name, icon_name, xdg_tags)
CATEGORIES = [
    ("Accessories", "applications-accessories", {"Utility"}),
    ("Development", "applications-development", {"Development"}),
    ("Education",   "applications-science",     {"Education"}),
    ("Games",       "applications-games",       {"Game"}),
    ("Graphics",    "applications-graphics",    {"Graphics"}),
    ("Internet",    "applications-internet",    {"Network"}),
    ("Multimedia",  "applications-multimedia",  {"AudioVideo", "Audio", "Video"}),
    ("Office",      "applications-office",      {"Office"}),
    ("Science",     "applications-science",     {"Science"}),
    ("Settings",    "preferences-system",       {"Settings"}),
    ("System",      "applications-system",      {"System"}),
]

CSS = b"""
window.app-menu-window,
window.app-menu-window.background,
.app-menu-window,
.app-menu-window scrolledwindow,
.app-menu-window viewport {
  background: transparent;
  box-shadow: none;
  border: none;
}

* {
  font-family: "Tamzen", "MesloLGS Nerd Font", monospace;
  font-size: 14px;
  color: #ebdbb2;
}

.menu-panel,
.submenu-panel {
  background-color: #1d2021;
  border: 1px solid #504945;
  border-radius: 0;
  padding: 6px;
}

.submenu-panel {
  margin-left: -1px;
}

button {
  background: transparent;
  border: none;
  border-radius: 0;
  box-shadow: none;
  outline: none;
  min-height: 0;
  min-width: 0;
  padding: 5px 8px;
  margin: 1px 0;
}

button:focus,
button:focus-visible {
  outline: none;
  box-shadow: none;
}

.category-btn:hover,
.category-btn.active,
.app-btn:hover {
  background-color: #282828;
}

.category-btn:hover label,
.category-btn.active label,
.app-btn:hover label {
  color: #fabd2f;
}

.category-btn:active,
.app-btn:active {
  background-color: #3c3836;
  box-shadow: inset 0 2px 0 0 rgba(0, 0, 0, 0.45);
}

.category-btn:active > *,
.app-btn:active > * {
  transform: translateY(1px);
}

.cat-arrow {
  color: #928374;
  margin-left: 12px;
}

.category-btn.active .cat-arrow,
.category-btn:hover .cat-arrow {
  color: #fabd2f;
}

.row-icon {
  margin-right: 8px;
}
"""


def spawn_detached(argv: list[str]) -> None:
    """Spawn a child process via Gio so GLib reaps it without zombies."""
    try:
        Gio.Subprocess.new(
            argv,
            Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE,
        )
    except GLib.Error:
        pass


def signal_existing(sig: int) -> bool:
    """Send signal to a running app_menu daemon if alive."""
    if not PID_FILE.exists():
        return False
    try:
        pid = int(PID_FILE.read_text().strip())
        cmdline = Path(f"/proc/{pid}/cmdline").read_bytes()
        if b"app_menu.py" in cmdline:
            os.kill(pid, sig)
            return True
    except (ValueError, OSError):
        pass
    PID_FILE.unlink(missing_ok=True)
    return False


def load_categorized_apps() -> list[tuple[str, str, list[Gio.AppInfo]]]:
    """Return non-empty (category_name, icon_name, sorted_apps) tuples."""
    buckets: dict[str, list[Gio.AppInfo]] = {name: [] for name, _, _ in CATEGORIES}
    other: list[Gio.AppInfo] = []
    seen_ids: set[str] = set()

    for app in Gio.AppInfo.get_all():
        if not app.should_show():
            continue
        app_id = app.get_id()
        if not app_id or app_id in seen_ids:
            continue
        seen_ids.add(app_id)

        raw_cats = app.get_categories() or ""
        tags = {c for c in raw_cats.split(";") if c}

        matched = False
        for name, _, cat_tags in CATEGORIES:
            if tags & cat_tags:
                buckets[name].append(app)
                matched = True
        if not matched:
            other.append(app)

    result: list[tuple[str, str, list[Gio.AppInfo]]] = []
    for name, icon, _ in CATEGORIES:
        apps = sorted(buckets[name], key=lambda a: (a.get_display_name() or "").lower())
        if apps:
            result.append((name, icon, apps))
    if other:
        other.sort(key=lambda a: (a.get_display_name() or "").lower())
        result.append(("Other", "applications-other", other))
    return result


class AppMenu(Gtk.Application):
    def __init__(self, show_on_start: bool = False) -> None:
        super().__init__(flags=Gio.ApplicationFlags.NON_UNIQUE)
        self.show_on_start = show_on_start
        self.win: Gtk.ApplicationWindow | None = None
        self.backdrop: Gtk.Box | None = None
        self.cat_panel: Gtk.Box | None = None
        self.submenu_panel: Gtk.Box | None = None
        self.submenu_scrolled: Gtk.ScrolledWindow | None = None
        self.submenu_list: Gtk.Box | None = None
        self.active_btn: Gtk.Button | None = None
        self.app_monitor: Gio.AppInfoMonitor | None = None

    def do_activate(self) -> None:
        self.hold()  # Keep daemon alive when window is hidden

        provider = Gtk.CssProvider()
        provider.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(),
            provider,
            Gtk.STYLE_PROVIDER_PRIORITY_USER + 1,
        )

        win = Gtk.ApplicationWindow(application=self)
        win.add_css_class("app-menu-window")
        win.set_decorated(False)
        win.set_hide_on_close(True)
        self.win = win

        Gtk4LayerShell.init_for_window(win)
        Gtk4LayerShell.set_namespace(win, "ironbar-app-menu")
        Gtk4LayerShell.set_layer(win, Gtk4LayerShell.Layer.OVERLAY)
        Gtk4LayerShell.set_exclusive_zone(win, -1)
        Gtk4LayerShell.set_keyboard_mode(win, Gtk4LayerShell.KeyboardMode.EXCLUSIVE)
        for edge in (
            Gtk4LayerShell.Edge.TOP,
            Gtk4LayerShell.Edge.BOTTOM,
            Gtk4LayerShell.Edge.LEFT,
            Gtk4LayerShell.Edge.RIGHT,
        ):
            Gtk4LayerShell.set_anchor(win, edge, True)

        key_ctrl = Gtk.EventControllerKey()
        key_ctrl.connect("key-pressed", self._on_key_pressed)
        win.add_controller(key_ctrl)

        self.backdrop = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        self.backdrop.set_hexpand(True)
        self.backdrop.set_vexpand(True)
        click_ctrl = Gtk.GestureClick()
        click_ctrl.connect("pressed", self._on_backdrop_click)
        self.backdrop.add_controller(click_ctrl)

        menu_container = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        menu_container.set_halign(Gtk.Align.START)
        menu_container.set_valign(Gtk.Align.START)
        menu_container.set_margin_top(28)

        self.cat_panel = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.cat_panel.add_css_class("menu-panel")
        self.cat_panel.set_size_request(185, -1)
        self.cat_panel.set_valign(Gtk.Align.START)

        self.submenu_panel = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.submenu_panel.add_css_class("submenu-panel")
        self.submenu_panel.set_size_request(240, -1)
        self.submenu_panel.set_valign(Gtk.Align.START)
        self.submenu_panel.set_visible(False)

        scrolled = Gtk.ScrolledWindow()
        scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.NEVER)
        scrolled.set_propagate_natural_height(True)
        scrolled.set_min_content_height(0)
        scrolled.set_max_content_height(460)
        self.submenu_scrolled = scrolled

        self.submenu_list = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self.submenu_list.set_valign(Gtk.Align.START)
        scrolled.set_child(self.submenu_list)
        self.submenu_panel.append(scrolled)

        menu_container.append(self.cat_panel)
        menu_container.append(self.submenu_panel)
        self.backdrop.append(menu_container)
        win.set_child(self.backdrop)

        self._rebuild_categories()

        # Automatically rebuild menu when desktop entries are installed/removed
        self.app_monitor = Gio.AppInfoMonitor.get()
        self.app_monitor.connect("changed", lambda _m: self._rebuild_categories())

        GLib.unix_signal_add(GLib.PRIORITY_HIGH, signal.SIGUSR1, self._on_toggle)
        GLib.unix_signal_add(GLib.PRIORITY_HIGH, signal.SIGTERM, self._on_quit)

        if self.show_on_start:
            self._show()

    def _rebuild_categories(self) -> None:
        assert self.cat_panel is not None
        self._reset_submenu()
        while child := self.cat_panel.get_first_child():
            self.cat_panel.remove(child)
        for name, icon_name, apps in load_categorized_apps():
            self.cat_panel.append(self._make_category_button(name, icon_name, apps))

    def _reset_submenu(self) -> None:
        if self.active_btn is not None:
            self.active_btn.remove_css_class("active")
            self.active_btn = None
        if self.submenu_panel is not None:
            self.submenu_panel.set_visible(False)

    def _show(self) -> None:
        self._reset_submenu()
        spawn_detached(["ironbar", "bar", "main", "hide-popup"])
        if self.win is not None:
            self.win.present()

    def _hide(self) -> None:
        self._reset_submenu()
        if self.win is not None:
            self.win.set_visible(False)

    def _on_toggle(self) -> bool:
        if self.win is None:
            return GLib.SOURCE_CONTINUE
        if self.win.get_visible():
            self._hide()
        else:
            self._show()
        return GLib.SOURCE_CONTINUE

    def _on_quit(self) -> bool:
        self.release()
        self.quit()
        return GLib.SOURCE_REMOVE

    def _make_category_button(
        self, name: str, icon_name: str, apps: list[Gio.AppInfo]
    ) -> Gtk.Button:
        btn = Gtk.Button()
        btn.add_css_class("category-btn")

        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        img = Gtk.Image.new_from_icon_name(icon_name)
        img.set_pixel_size(16)
        img.add_css_class("row-icon")

        lbl = Gtk.Label(label=name, xalign=0.0)
        lbl.set_hexpand(True)

        arrow = Gtk.Label(label="▸")
        arrow.add_css_class("cat-arrow")

        row.append(img)
        row.append(lbl)
        row.append(arrow)
        btn.set_child(row)

        motion = Gtk.EventControllerMotion()
        motion.connect("enter", lambda _c, _x, _y, b=btn, a=apps: self._show_category(b, a))
        btn.add_controller(motion)
        btn.connect("clicked", lambda b, a=apps: self._show_category(b, a))
        return btn

    def _show_category(self, btn: Gtk.Button, apps: list[Gio.AppInfo]) -> None:
        if self.active_btn is btn and self.submenu_panel and self.submenu_panel.get_visible():
            return

        if self.active_btn is not None:
            self.active_btn.remove_css_class("active")
        self.active_btn = btn
        btn.add_css_class("active")

        assert (
            self.submenu_list is not None
            and self.submenu_panel is not None
            and self.submenu_scrolled is not None
        )
        while child := self.submenu_list.get_first_child():
            self.submenu_list.remove(child)

        for app in apps:
            self.submenu_list.append(self._make_app_button(app))

        vpolicy = Gtk.PolicyType.AUTOMATIC if len(apps) > 14 else Gtk.PolicyType.NEVER
        self.submenu_scrolled.set_policy(Gtk.PolicyType.NEVER, vpolicy)
        self.submenu_panel.set_visible(True)

    def _make_app_button(self, app: Gio.AppInfo) -> Gtk.Button:
        btn = Gtk.Button()
        btn.add_css_class("app-btn")

        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        gicon = app.get_icon()
        if gicon is not None:
            img = Gtk.Image.new_from_gicon(gicon)
        else:
            img = Gtk.Image.new_from_icon_name("application-x-executable")
        img.set_pixel_size(16)
        img.add_css_class("row-icon")

        lbl = Gtk.Label(label=app.get_display_name() or app.get_name(), xalign=0.0)
        lbl.set_hexpand(True)
        lbl.set_ellipsize(Pango.EllipsizeMode.END)
        lbl.set_max_width_chars(28)

        row.append(img)
        row.append(lbl)
        btn.set_child(row)

        app_id = app.get_id()
        btn.connect("clicked", lambda _b, aid=app_id: self._launch_app(aid))
        return btn

    def _launch_app(self, app_id: str | None) -> None:
        if app_id:
            spawn_detached(["swaymsg", "exec", "--", f"gtk-launch {shlex.quote(app_id)}"])
        self._hide()

    def _on_key_pressed(self, _ctrl, keyval: int, _keycode: int, _state) -> bool:
        if keyval == Gdk.KEY_Escape:
            self._hide()
            return True
        return False

    def _on_backdrop_click(self, _gesture, _n_press: int, x: float, y: float) -> None:
        assert self.backdrop is not None
        for panel in (self.cat_panel, self.submenu_panel):
            if panel is None or not panel.get_visible():
                continue
            ok, rect = panel.compute_bounds(self.backdrop)
            if ok and (
                rect.origin.x <= x <= rect.origin.x + rect.size.width
                and rect.origin.y <= y <= rect.origin.y + rect.size.height
            ):
                return
        self._hide()


def main() -> None:
    if "--list" in sys.argv:
        for name, _, apps in load_categorized_apps():
            print(f"{name}: {len(apps)}")
        return

    if "--daemon" not in sys.argv and signal_existing(signal.SIGUSR1):
        return

    # Replace any stale daemon if --daemon is passed
    if "--daemon" in sys.argv:
        signal_existing(signal.SIGTERM)

    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    PID_FILE.write_text(str(os.getpid()))

    app = AppMenu(show_on_start="--show" in sys.argv or "--daemon" not in sys.argv)
    try:
        app.run(None)
    finally:
        try:
            if PID_FILE.exists() and PID_FILE.read_text().strip() == str(os.getpid()):
                PID_FILE.unlink(missing_ok=True)
        except OSError:
            pass


if __name__ == "__main__":
    main()
