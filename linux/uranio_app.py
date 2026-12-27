#!/usr/bin/env python3
"""Uranio como app de escritorio: el dashboard en su propia ventana (GTK4 + WebKit)."""
import sys
import threading

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
gi.require_version("WebKit", "6.0")
from gi.repository import Adw, Gdk, Gio, WebKit

import uranio_server

URL = f"http://127.0.0.1:{uranio_server.PORT}/"


class App(Adw.Application):
    def __init__(self):
        super().__init__(application_id="com.uranio.Uranio")
        self.window = None

    def do_activate(self):
        if self.window:
            self.window.present()
            return
        try:
            server = uranio_server.start()
            threading.Thread(target=server.serve_forever, daemon=True).start()
        except OSError:
            pass  # ya lo tiene abierto el servicio que arranca con la sesión

        Adw.StyleManager.get_default().set_color_scheme(Adw.ColorScheme.FORCE_DARK)
        view = WebKit.WebView()
        background = Gdk.RGBA()
        background.parse("#08080f")
        view.set_background_color(background)
        view.connect("decide-policy", self.decide)
        view.load_uri(URL)

        layout = Adw.ToolbarView()
        layout.add_top_bar(Adw.HeaderBar())
        layout.set_content(view)
        self.window = Adw.ApplicationWindow(application=self, title="Uranio",
                                            default_width=1180, default_height=780, content=layout)
        self.window.present()

    def decide(self, view, decision, kind):
        """Lo que no sea el dashboard se abre en el navegador de siempre."""
        if kind == WebKit.PolicyDecisionType.RESPONSE:
            return False
        uri = decision.get_navigation_action().get_request().get_uri()
        if uri.startswith(URL):
            return False
        if uri.startswith("https://"):
            Gio.AppInfo.launch_default_for_uri(uri, None)
        decision.ignore()
        return True


if __name__ == "__main__":
    sys.exit(App().run(sys.argv))
