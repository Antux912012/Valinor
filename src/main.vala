namespace Valinor {
    public class Application : Adw.Application {
        private bool _css_loaded = false;

        public Application () {
            Object (
                application_id: "io.github.antux912012.Valinor",
                flags: GLib.ApplicationFlags.DEFAULT_FLAGS
            );
        }

        protected override void startup () {
            base.startup ();

            Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.DEFAULT;

            set_accels_for_action ("win.new-chat", { "<Control>n" });
            set_accels_for_action ("win.toggle-sidebar", { "F9" });
            set_accels_for_action ("win.open-model", { "<Control>o" });
            set_accels_for_action ("win.preferences", { "<Control>comma" });
            set_accels_for_action ("win.shortcuts", { "<Control>question" });
            set_accels_for_action ("win.clear-output", { "<Control>l" });

            var quit_act = new GLib.SimpleAction ("quit", null);
            quit_act.activate.connect (() => quit ());
            add_action (quit_act);
            set_accels_for_action ("app.quit", { "<Control>q" });
        }

        protected override void activate () {
            setup_icon_theme ();
            load_nord_css ();

            var win = active_window as Valinor.Window;
            if (win == null) {
                win = new Valinor.Window (this);
            }
            /* Strict Lazy Initialization: present immediately before HAL/model scan */
            win.present ();
        }

        protected override void shutdown () {
            var win = active_window as Valinor.Window;
            if (win != null) {
                win.shutdown_runtime ();
            }
            base.shutdown ();
        }

        private void setup_icon_theme () {
            var display = Gdk.Display.get_default ();
            if (display == null) {
                return;
            }
            Gtk.IconTheme.get_for_display (display).add_resource_path (
                "/io/github/antux912012/Valinor/icons/hicolor"
            );
            var theme = Gtk.IconTheme.get_for_display (display);
            if (theme.has_icon ("io.github.antux912012.Valinor")) {
                return;
            }
            string dev_icons = GLib.Path.build_filename ("data", "icons");
            if (GLib.FileUtils.test (dev_icons, GLib.FileTest.IS_DIR)) {
                theme.add_search_path (dev_icons);
            }
            string? snap = GLib.Environment.get_variable ("SNAP");
            if (snap != null && snap.length > 0) {
                string snap_icons = GLib.Path.build_filename (snap, "usr", "share", "icons");
                if (GLib.FileUtils.test (snap_icons, GLib.FileTest.IS_DIR)) {
                    theme.add_search_path (snap_icons);
                }
            }
        }

        private void load_nord_css () {
            if (_css_loaded) {
                return;
            }
            _css_loaded = true;

            var display = Gdk.Display.get_default ();
            if (display == null) {
                return;
            }
            Gtk.IconTheme.get_for_display (display).add_resource_path (
                "/io/github/antux912012/Valinor/icons/hicolor"
            );

            var provider = new Gtk.CssProvider ();
            try {
                GLib.resources_get_info (
                    "/io/github/antux912012/Valinor/style-nord.css",
                    GLib.ResourceLookupFlags.NONE,
                    null,
                    null
                );
                provider.load_from_resource ("/io/github/antux912012/Valinor/style-nord.css");
            } catch (GLib.Error e) {
                /* Fallback for uninstalled/dev runs */
                string fallback = GLib.Path.build_filename ("data", "style-nord.css");
                if (GLib.FileUtils.test (fallback, GLib.FileTest.EXISTS)) {
                    provider.load_from_path (fallback);
                }
            }

            Gtk.StyleContext.add_provider_for_display (
                display,
                provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            );
        }
    }
}

int main (string[] args) {
    var app = new Valinor.Application ();
    return app.run (args);
}
