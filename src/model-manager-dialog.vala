namespace Valinor {
    public class ModelItem : GLib.Object {
        public string path { get; private set; }
        public string name { get; private set; }
        public string dir { get; private set; }
        public uint64 size_bytes { get; private set; }
        public string size_display { get; private set; }
        public bool is_sulimo_optimized { get; private set; }
        public bool is_placeholder { get; private set; }

        public ModelItem (string path, bool is_placeholder = false) {
            this.path = path;
            this.is_placeholder = is_placeholder;
            if (is_placeholder) {
                this.name = "No GGUF models found";
                this.dir = "Use Open File to select a .gguf model";
                this.size_bytes = 0;
                this.size_display = "";
                this.is_sulimo_optimized = false;
            } else {
                this.name = GLib.Path.get_basename (path);
                this.dir = GLib.Path.get_dirname (path);
                this.size_bytes = query_file_size (path);
                this.size_display = format_size (this.size_bytes);
                string lower = this.name.down ();
                this.is_sulimo_optimized = lower.contains (".repacked") ||
                    lower.contains ("anti4k") ||
                    lower.contains ("sulimo") ||
                    lower.contains ("elrond");
            }
        }

        private static uint64 query_file_size (string path) {
            try {
                var file = GLib.File.new_for_path (path);
                var info = file.query_info (GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE);
                return (uint64) info.get_size ();
            } catch (GLib.Error e) {
                return 0;
            }
        }

        private static string format_size (uint64 bytes) {
            if (bytes == 0) {
                return "0 B";
            }
            double gb = (double) bytes / (1024.0 * 1024.0 * 1024.0);
            if (gb >= 1.0) {
                return "%.2f GB".printf (gb);
            }
            double mb = (double) bytes / (1024.0 * 1024.0);
            if (mb >= 1.0) {
                return "%.1f MB".printf (mb);
            }
            return "%llu KB".printf (bytes / 1024);
        }
    }

    public class ModelManagerDialog : Adw.Dialog {
        private GLib.ListStore _model_store;
        private Gtk.Window? _parent_win;
        private Gtk.ListBox _installed_list;
        private Gtk.ListBox _recommended_list;
        private GLib.Cancellable? _opt_cancellable = null;

        public signal void model_load_requested (string path);
        public signal void model_added (string path);
        public signal void rescan_requested ();
        public signal void toast_requested (string message);

        public ModelManagerDialog (GLib.ListStore model_store, Gtk.Window? parent_win) {
            Object (
                title: "Model Manager",
                content_width: 680,
                content_height: 520
            );
            _model_store = model_store;
            _parent_win = parent_win;

            build_ui ();
            _model_store.items_changed.connect ((pos, rem, add) => {
                refresh_recommended_list ();
            });
        }

        ~ModelManagerDialog () {
            if (_opt_cancellable != null) {
                _opt_cancellable.cancel ();
                _opt_cancellable = null;
            }
        }

        private void build_ui () {
            var toolbar_view = new Adw.ToolbarView ();
            var header = new Adw.HeaderBar ();

            var stack = new Adw.ViewStack ();
            var switcher = new Adw.ViewSwitcher ();
            switcher.stack = stack;
            switcher.policy = Adw.ViewSwitcherPolicy.WIDE;
            header.title_widget = switcher;

            var open_btn = new Gtk.Button.from_icon_name ("document-open-symbolic");
            open_btn.tooltip_text = "Open GGUF File";
            open_btn.clicked.connect (() => open_file_dialog ());
            header.pack_start (open_btn);

            var rescan_btn = new Gtk.Button.from_icon_name ("view-refresh-symbolic");
            rescan_btn.tooltip_text = "Rescan Model Directories";
            rescan_btn.clicked.connect (() => rescan_requested ());
            header.pack_end (rescan_btn);

            toolbar_view.add_top_bar (header);

            /* Tab 1: Installed GGUFs */
            var installed_page = build_installed_tab ();
            var p1 = stack.add_titled_with_icon (
                installed_page,
                "installed",
                "Installed GGUFs",
                "drive-harddisk-symbolic"
            );
            p1.title = "Installed GGUFs";

            /* Tab 2: Recommended (Elrond) */
            var rec_page = build_recommended_tab ();
            var p2 = stack.add_titled_with_icon (
                rec_page,
                "recommended",
                "Recommended (Elrond)",
                "starred-symbolic"
            );
            p2.title = "Recommended (Elrond)";

            toolbar_view.content = stack;
            this.child = toolbar_view;
        }

        private Gtk.Widget build_installed_tab () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            box.margin_top = 12;
            box.margin_bottom = 12;
            box.margin_start = 12;
            box.margin_end = 12;

            var top_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var info_lbl = new Gtk.Label ("Discovered local GGUF models (~/Models, ~/.cache/huggingface/hub)");
            info_lbl.xalign = 0;
            info_lbl.hexpand = true;
            info_lbl.add_css_class ("dim-label");
            info_lbl.ellipsize = Pango.EllipsizeMode.END;
            top_row.append (info_lbl);

            var open_file_btn = new Gtk.Button.with_label ("Open File…");
            open_file_btn.add_css_class ("suggested-action");
            open_file_btn.clicked.connect (() => open_file_dialog ());
            top_row.append (open_file_btn);
            box.append (top_row);

            _installed_list = new Gtk.ListBox ();
            _installed_list.selection_mode = Gtk.SelectionMode.NONE;
            _installed_list.add_css_class ("boxed-list");
            _installed_list.bind_model (_model_store, (item) => {
                return create_installed_row ((ModelItem) item);
            });

            var scroll = new Gtk.ScrolledWindow ();
            scroll.vexpand = true;
            scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scroll.child = _installed_list;
            box.append (scroll);

            return box;
        }

        private Gtk.Widget create_installed_row (ModelItem mi) {
            var row = new Adw.ActionRow ();
            row.title = mi.name;
            if (mi.is_placeholder) {
                row.subtitle = mi.dir;
                row.activatable = false;
                return row;
            }

            row.subtitle = "%s • %s".printf (mi.size_display, mi.dir);

            var badge = new Gtk.Label (mi.is_sulimo_optimized ? "Sulimo Anti-4K" : "Standard GGUF");
            badge.valign = Gtk.Align.CENTER;
            badge.add_css_class ("hud-pill");
            if (mi.is_sulimo_optimized) {
                badge.add_css_class ("pill-ok");
            }
            row.add_suffix (badge);

            var opt_btn = new Gtk.Button.with_label ("Optimize");
            opt_btn.tooltip_text = "Run sulimo-opt repack for DDR4 Anti-4K layout";
            opt_btn.valign = Gtk.Align.CENTER;

            var cancel_btn = new Gtk.Button.from_icon_name ("process-stop-symbolic");
            cancel_btn.tooltip_text = "Cancel Optimization";
            cancel_btn.add_css_class ("destructive-action");
            cancel_btn.valign = Gtk.Align.CENTER;
            cancel_btn.visible = false;

            opt_btn.clicked.connect (() => run_optimizer (mi.path, opt_btn, cancel_btn));
            cancel_btn.clicked.connect (() => {
                if (_opt_cancellable != null) {
                    _opt_cancellable.cancel ();
                }
            });

            row.add_suffix (opt_btn);
            row.add_suffix (cancel_btn);

            var load_btn = new Gtk.Button.with_label ("Load");
            load_btn.add_css_class ("suggested-action");
            load_btn.valign = Gtk.Align.CENTER;
            load_btn.clicked.connect (() => {
                model_load_requested (mi.path);
                this.close ();
            });
            row.add_suffix (load_btn);

            return row;
        }

        private Gtk.Widget build_recommended_tab () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            box.margin_top = 12;
            box.margin_bottom = 12;
            box.margin_start = 12;
            box.margin_end = 12;

            var desc = new Gtk.Label ("Curated Elrond GGUF models tuned for Sulimo Anti-4K & Hybrid streaming.");
            desc.xalign = 0;
            desc.wrap = true;
            desc.add_css_class ("dim-label");
            box.append (desc);

            _recommended_list = new Gtk.ListBox ();
            _recommended_list.selection_mode = Gtk.SelectionMode.NONE;
            _recommended_list.add_css_class ("boxed-list");

            var scroll = new Gtk.ScrolledWindow ();
            scroll.vexpand = true;
            scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scroll.child = _recommended_list;
            box.append (scroll);

            refresh_recommended_list ();
            return box;
        }

        private void refresh_recommended_list () {
            if (_recommended_list == null) {
                return;
            }
            Gtk.Widget? child;
            while ((child = _recommended_list.get_first_child ()) != null) {
                _recommended_list.remove (child);
            }

            add_recommended_row (
                "Elrond-mini-test-llm",
                "LFM2.5-2.6B Sulimo • 1.61 GB",
                "Fast dense model ideal for 4-8 GB DDR4 laptops",
                { "elrond-mini", "lfm2.5-2.6b" },
                "hf.co/arda-tech/Elrond-mini-test-llm"
            );
            add_recommended_row (
                "Elrond-test-llm",
                "LFM2.5-8B-A1B Sulimo • 5.00 GB",
                "MoE sparse-fetch model tuned for NVMe Hybrid streaming",
                { "elrond-test", "lfm2.5-8b" },
                "hf.co/arda-tech/Elrond-test-llm"
            );
        }

        private string? find_local_match (string[] patterns) {
            uint n = _model_store.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var item = _model_store.get_item (i) as ModelItem;
                if (item == null || item.is_placeholder) {
                    continue;
                }
                string lower = item.name.down ();
                foreach (unowned string pat in patterns) {
                    if (lower.contains (pat)) {
                        return item.path;
                    }
                }
            }
            return null;
        }

        private void add_recommended_row (
            string title,
            string spec,
            string subtitle,
            string[] match_patterns,
            string hf_ref
        ) {
            string? local_path = find_local_match (match_patterns);
            var row = new Adw.ActionRow ();
            row.title = "%s (%s)".printf (title, spec);
            row.subtitle = subtitle;

            var status_pill = new Gtk.Label (local_path != null ? "Installed Locally" : "Not Downloaded");
            status_pill.valign = Gtk.Align.CENTER;
            status_pill.add_css_class ("hud-pill");
            status_pill.add_css_class (local_path != null ? "pill-ok" : "pill-warn");
            row.add_suffix (status_pill);

            if (local_path != null) {
                string found_path = local_path;
                var load_btn = new Gtk.Button.with_label ("Load");
                load_btn.add_css_class ("suggested-action");
                load_btn.valign = Gtk.Align.CENTER;
                load_btn.clicked.connect (() => {
                    model_load_requested (found_path);
                    this.close ();
                });
                row.add_suffix (load_btn);
            } else {
                var open_btn = new Gtk.Button.with_label ("Open Local…");
                open_btn.valign = Gtk.Align.CENTER;
                open_btn.clicked.connect (() => open_file_dialog ());
                row.add_suffix (open_btn);

                var dl_btn = new Gtk.Button.from_icon_name ("folder-download-symbolic");
                dl_btn.tooltip_text = "Copy HuggingFace reference & show ~/Models instructions";
                dl_btn.valign = Gtk.Align.CENTER;
                dl_btn.clicked.connect (() => {
                    var display = Gdk.Display.get_default ();
                    if (display != null) {
                        display.get_clipboard ().set_text (hf_ref);
                    }
                    toast_requested ("Copied %s — place .gguf in ~/Models".printf (hf_ref));
                });
                row.add_suffix (dl_btn);
            }

            _recommended_list.append (row);
        }

        private void open_file_dialog () {
            var dialog = new Gtk.FileDialog ();
            dialog.title = "Select GGUF Model";
            var filter = new Gtk.FileFilter ();
            filter.name = "GGUF Models (*.gguf)";
            filter.add_pattern ("*.gguf");
            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            filters.append (filter);
            dialog.filters = filters;

            dialog.open.begin (_parent_win, null, (obj, res) => {
                try {
                    var file = dialog.open.end (res);
                    if (file != null) {
                        string? path = file.get_path ();
                        if (path != null) {
                            model_added (path);
                            model_load_requested (path);
                            this.close ();
                        }
                    }
                } catch (GLib.Error e) {
                    if (!(e is Gtk.DialogError.DISMISSED)) {
                        toast_requested ("Failed to open file: %s".printf (e.message));
                    }
                }
            });
        }

        private static string? find_sulimo_opt () {
            string? opt_bin = GLib.Environment.find_program_in_path ("sulimo-opt");
            if (opt_bin != null) {
                return opt_bin;
            }
            string? snap_dir = GLib.Environment.get_variable ("SNAP");
            if (snap_dir != null && snap_dir.length > 0) {
                string snap_opt = GLib.Path.build_filename (snap_dir, "usr", "bin", "sulimo-opt");
                if (GLib.FileUtils.test (snap_opt, GLib.FileTest.IS_EXECUTABLE)) {
                    return snap_opt;
                }
            }
            if (GLib.FileUtils.test ("/app/bin/sulimo-opt", GLib.FileTest.IS_EXECUTABLE)) {
                return "/app/bin/sulimo-opt";
            }
            return null;
        }

        private void run_optimizer (string model_path, Gtk.Button opt_btn, Gtk.Button cancel_btn) {
            if (_opt_cancellable != null) {
                toast_requested ("Another optimization is already running.");
                return;
            }
            string? opt_bin = find_sulimo_opt ();
            if (opt_bin == null) {
                toast_requested ("sulimo-opt binary not found in PATH or $SNAP/usr/bin.");
                return;
            }

            string out_path = model_path + ".repacked.gguf";
            string[] argv = { opt_bin, "repack", model_path, out_path, null };

            try {
                var sub = new GLib.Subprocess.newv (
                    argv,
                    GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
                );
                _opt_cancellable = new GLib.Cancellable ();
                _opt_cancellable.cancelled.connect (() => {
                    sub.force_exit ();
                });

                opt_btn.sensitive = false;
                cancel_btn.visible = true;

                sub.communicate_utf8_async.begin (null, _opt_cancellable, (obj, res) => {
                    opt_btn.sensitive = true;
                    cancel_btn.visible = false;
                    _opt_cancellable = null;

                    try {
                        string stdout_str;
                        string stderr_str;
                        sub.communicate_utf8_async.end (res, out stdout_str, out stderr_str);
                        if (sub.get_successful ()) {
                            toast_requested ("Repack complete: %s".printf (GLib.Path.get_basename (out_path)));
                            model_added (out_path);
                        } else {
                            toast_requested ("sulimo-opt failed: %s".printf (stderr_str.strip ()));
                        }
                    } catch (GLib.Error e) {
                        if (e is GLib.IOError.CANCELLED) {
                            toast_requested ("Model optimization cancelled.");
                        } else {
                            toast_requested ("sulimo-opt error: %s".printf (e.message));
                        }
                    }
                });
            } catch (GLib.Error e) {
                opt_btn.sensitive = true;
                cancel_btn.visible = false;
                _opt_cancellable = null;
                toast_requested ("Failed to launch sulimo-opt: %s".printf (e.message));
            }
        }
    }
}
