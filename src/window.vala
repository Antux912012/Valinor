namespace Valinor {
    private class HwProbeResult : GLib.Object {
        public Sulimo.HwProfile profile;
        public bool ok;

        public HwProbeResult (Sulimo.HwProfile profile, bool ok) {
            this.profile = profile;
            this.ok = ok;
        }
    }

    private class ModelScanResult : GLib.Object {
        public GLib.GenericArray<string> paths;

        public ModelScanResult (owned GLib.GenericArray<string> paths) {
            this.paths = (owned) paths;
        }
    }

    public class Window : Adw.ApplicationWindow {
        private ProviderManager _provider_mgr;
        private Sulimo.HwProfile _hw_profile;

        private Adw.ToastOverlay _toast_overlay;
        private Adw.NavigationSplitView _split_view;
        private Adw.Banner _alert_banner;
        private Gtk.Revealer _hud_revealer;
        private HudBar _hud_bar;

        /* Sidebar & Session state */
        private GLib.ListStore _session_store;
        private Gtk.FilterListModel _filtered_sessions;
        private Gtk.CustomFilter _session_filter;
        private string _search_query = "";
        private Gtk.ListBox _session_list;
        private ChatSession _active_session;
        private int _session_counter = 1;

        /* Headerbar & Engine controls */
        private Gtk.DropDown _header_model_dropdown;
        private bool _updating_model_dropdown = false;
        private Gtk.Label _engine_badge;
        private Gtk.DropDown _provider_dropdown;
        private GLib.ListStore _model_store;
        private Adw.WindowTitle _content_title;
        private Gtk.Label _kv_status_label;

        /* Chat & Composer */
        private ChatView _chat_view;
        private Gtk.TextView _composer_view;
        private Gtk.TextBuffer _composer_buffer;
        private Gtk.Label _composer_placeholder;
        private Gtk.Button _send_btn;
        private Gtk.Button _stop_btn;

        private string? _selected_model_path = null;
        private GLib.Cancellable? _gen_cancellable = null;

        /* 60fps Token Batching state */
        private GLib.StringBuilder _token_batch;
        private GLib.Mutex _batch_mutex;
        private uint _flush_tick_id = 0;
        private bool _is_generating = false;
        private uint _telemetry_timer_id = 0;
        private ChatMessage? _streaming_msg = null;
        private uint32 _stream_token_count = 0;

        /* Sampler settings */
        private float _temperature = 0.7f;
        private float _top_p = 0.9f;
        private int _top_k = 40;
        private float _min_p = 0.05f;
        private float _repeat_penalty = 1.1f;
        private uint64 _seed = 42;

        public Window (Adw.Application app) {
            Object (
                application: app,
                title: "Valinor",
                default_width: 1160,
                default_height: 760
            );
            add_css_class ("valinor-window");

            _provider_mgr = new ProviderManager ();
            _token_batch = new GLib.StringBuilder ();
            _hw_profile = Sulimo.HwProfile ();
            _model_store = new GLib.ListStore (typeof (ModelItem));
            _session_store = new GLib.ListStore (typeof (ChatSession));

            setup_actions ();
            build_ui ();
            setup_breakpoint ();
            create_new_session ();
            connect_signals ();
            this.close_request.connect (() => {
                shutdown_runtime ();
                return false;
            });
            schedule_lazy_probe ();
        }

        public void shutdown_runtime () {
            if (_flush_tick_id != 0) {
                _chat_view.remove_tick_callback (_flush_tick_id);
                _flush_tick_id = 0;
            }
            if (_telemetry_timer_id != 0) {
                GLib.Source.remove (_telemetry_timer_id);
                _telemetry_timer_id = 0;
            }
            if (_gen_cancellable != null) {
                _gen_cancellable.cancel ();
                _gen_cancellable = null;
            }
            _provider_mgr.shutdown ();
        }

        ~Window () {
            shutdown_runtime ();
        }

        private void setup_actions () {
            var new_chat_act = new GLib.SimpleAction ("new-chat", null);
            new_chat_act.activate.connect (() => create_new_session ());
            add_action (new_chat_act);

            var toggle_sb_act = new GLib.SimpleAction ("toggle-sidebar", null);
            toggle_sb_act.activate.connect (() => {
                if (_split_view.collapsed) {
                    if (_split_view.show_content) {
                        _split_view.show_content = false;
                    } else {
                        _split_view.collapsed = false;
                        _split_view.show_content = true;
                    }
                } else {
                    _split_view.collapsed = true;
                    _split_view.show_content = true;
                }
            });
            add_action (toggle_sb_act);

            var open_act = new GLib.SimpleAction ("open-model", null);
            open_act.activate.connect (() => open_model_dialog ());
            add_action (open_act);

            var manage_act = new GLib.SimpleAction ("manage-models", null);
            manage_act.activate.connect (() => show_model_manager ());
            add_action (manage_act);

            var prefs_act = new GLib.SimpleAction ("preferences", null);
            prefs_act.activate.connect (() => show_preferences_dialog ());
            add_action (prefs_act);

            var shortcuts_act = new GLib.SimpleAction ("shortcuts", null);
            shortcuts_act.activate.connect (() => show_shortcuts_dialog ());
            add_action (shortcuts_act);

            var about_act = new GLib.SimpleAction ("about", null);
            about_act.activate.connect (() => show_about_dialog ());
            add_action (about_act);

            var clear_act = new GLib.SimpleAction ("clear-output", null);
            clear_act.activate.connect (() => {
                if (!_is_generating && _active_session != null) {
                    _active_session.clear ();
                    _active_session.title = "New Chat";
                    sync_session_title ();
                }
            });
            add_action (clear_act);
        }

        private void setup_breakpoint () {
            var bp = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-width: 720sp"));
            bp.add_setter (_split_view, "collapsed", true);
            this.add_breakpoint (bp);
        }

        private void build_ui () {
            _toast_overlay = new Adw.ToastOverlay ();

            _split_view = new Adw.NavigationSplitView ();
            _split_view.min_sidebar_width = 270;
            _split_view.max_sidebar_width = 340;
            _split_view.show_content = true;

            _split_view.sidebar = build_sidebar_page ();
            _split_view.content = build_content_page ();

            _toast_overlay.child = _split_view;
            content = _toast_overlay;
        }

        private Adw.NavigationPage build_sidebar_page () {
            var sidebar_toolbar = new Adw.ToolbarView ();
            var sidebar_header = new Adw.HeaderBar ();

            var new_chat_btn = new Gtk.Button.from_icon_name ("list-add-symbolic");
            new_chat_btn.tooltip_text = "New Chat (Ctrl+N)";
            new_chat_btn.action_name = "win.new-chat";
            sidebar_header.pack_start (new_chat_btn);

            sidebar_header.title_widget = new Adw.WindowTitle ("Valinor", null);

            var menu = new GLib.Menu ();
            menu.append ("Model Manager", "win.manage-models");
            menu.append ("Open GGUF File…", "win.open-model");
            var sec2 = new GLib.Menu ();
            sec2.append ("Preferences", "win.preferences");
            sec2.append ("Keyboard Shortcuts", "win.shortcuts");
            sec2.append ("About Valinor", "win.about");
            menu.append_section (null, sec2);

            var menu_btn = new Gtk.MenuButton ();
            menu_btn.icon_name = "open-menu-symbolic";
            menu_btn.tooltip_text = "Main Menu";
            menu_btn.menu_model = menu;
            sidebar_header.pack_end (menu_btn);

            var models_btn = new Gtk.Button.from_icon_name ("drive-harddisk-symbolic");
            models_btn.tooltip_text = "Model Manager";
            models_btn.action_name = "win.manage-models";
            sidebar_header.pack_end (models_btn);

            sidebar_toolbar.add_top_bar (sidebar_header);

            var sidebar_body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            sidebar_body.add_css_class ("sidebar-panel");

            /* Search Entry */
            var search_entry = new Gtk.SearchEntry ();
            search_entry.placeholder_text = "Search conversations…";
            search_entry.margin_top = 12;
            search_entry.margin_bottom = 8;
            search_entry.margin_start = 12;
            search_entry.margin_end = 12;
            search_entry.search_changed.connect (() => {
                _search_query = search_entry.text.strip ().down ();
                _session_filter.changed (Gtk.FilterChange.DIFFERENT);
            });
            sidebar_body.append (search_entry);

            /* Filtered Conversations List */
            _session_filter = new Gtk.CustomFilter ((item) => {
                if (_search_query == "") {
                    return true;
                }
                var s = item as ChatSession;
                return s != null && s.title.down ().contains (_search_query);
            });
            _filtered_sessions = new Gtk.FilterListModel (_session_store, _session_filter);

            _session_list = new Gtk.ListBox ();
            _session_list.selection_mode = Gtk.SelectionMode.SINGLE;
            _session_list.add_css_class ("navigation-sidebar");
            _session_list.bind_model (_filtered_sessions, (item) => create_session_row ((ChatSession) item));

            var list_scroll = new Gtk.ScrolledWindow ();
            list_scroll.vexpand = true;
            list_scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            list_scroll.child = _session_list;
            sidebar_body.append (list_scroll);

            /* Compact Bottom Engine Selector + KV Status */
            var footer = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            footer.add_css_class ("sidebar-footer");

            var eng_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var eng_lbl = new Gtk.Label ("ENGINE");
            eng_lbl.add_css_class ("sidebar-section-title");
            eng_lbl.xalign = 0;
            eng_lbl.hexpand = true;
            eng_row.append (eng_lbl);

            var kv_clear_btn = new Gtk.Button.from_icon_name ("edit-clear-symbolic");
            kv_clear_btn.tooltip_text = "Clear Prefix KV-Cache";
            kv_clear_btn.add_css_class ("flat");
            kv_clear_btn.clicked.connect (() => on_clear_kv_cache ());
            eng_row.append (kv_clear_btn);
            footer.append (eng_row);

            var provider_names = new Gtk.StringList (null);
            for (uint i = 0; i < _provider_mgr.count (); i++) {
                var p = _provider_mgr.get_provider (i);
                if (p != null) {
                    provider_names.append (short_engine_name (p));
                }
            }
            _provider_dropdown = new Gtk.DropDown (provider_names, null);
            _provider_dropdown.selected = 0;
            footer.append (_provider_dropdown);

            _kv_status_label = new Gtk.Label ("KV-Cache: 0 tokens");
            _kv_status_label.xalign = 0;
            _kv_status_label.add_css_class ("caption");
            _kv_status_label.add_css_class ("dim-label");
            footer.append (_kv_status_label);

            sidebar_body.append (footer);
            sidebar_toolbar.content = sidebar_body;

            return new Adw.NavigationPage (sidebar_toolbar, "Chats");
        }

        private Gtk.Widget create_session_row (ChatSession session) {
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            box.margin_top = 6;
            box.margin_bottom = 6;
            box.margin_start = 6;
            box.margin_end = 4;

            var lbl = new Gtk.Label (session.title);
            lbl.xalign = 0;
            lbl.hexpand = true;
            lbl.ellipsize = Pango.EllipsizeMode.END;
            session.notify["title"].connect (() => {
                lbl.label = session.title;
            });
            box.append (lbl);

            var del_btn = new Gtk.Button.from_icon_name ("user-trash-symbolic");
            del_btn.add_css_class ("flat");
            del_btn.tooltip_text = "Delete conversation";
            del_btn.clicked.connect (() => delete_session (session));
            box.append (del_btn);

            row.child = box;
            row.set_data<ChatSession> ("chat-session", session);
            return row;
        }

        private Adw.NavigationPage build_content_page () {
            var content_toolbar = new Adw.ToolbarView ();
            var content_header = new Adw.HeaderBar ();

            /* Start: Sidebar Toggle + Headerbar Model Selector + Engine Badge */
            var sidebar_toggle = new Gtk.Button.from_icon_name ("sidebar-show-symbolic");
            sidebar_toggle.tooltip_text = "Toggle Sidebar (F9)";
            sidebar_toggle.action_name = "win.toggle-sidebar";
            content_header.pack_start (sidebar_toggle);

            var model_expr = new Gtk.PropertyExpression (typeof (ModelItem), null, "name");
            _header_model_dropdown = new Gtk.DropDown (_model_store, model_expr);
            _header_model_dropdown.tooltip_text = "Select GGUF Model";
            content_header.pack_start (_header_model_dropdown);

            var active_p = _provider_mgr.active_provider;
            _engine_badge = new Gtk.Label (active_p != null ? short_engine_name (active_p) : "Sulimo");
            _engine_badge.add_css_class ("model-pill");
            content_header.pack_start (_engine_badge);

            /* Center: Conversation Title */
            _content_title = new Adw.WindowTitle ("New Chat", "No model loaded");
            content_header.title_widget = _content_title;

            /* End: HUD Toggle + Clear Chat */
            var hud_toggle = new Gtk.ToggleButton ();
            hud_toggle.icon_name = "utilities-system-monitor-symbolic";
            hud_toggle.tooltip_text = "Toggle Hardware & Performance HUD";
            hud_toggle.active = true;
            content_header.pack_end (hud_toggle);

            var clear_btn = new Gtk.Button.from_icon_name ("edit-clear-all-symbolic");
            clear_btn.tooltip_text = "Clear Chat (Ctrl+L)";
            clear_btn.action_name = "win.clear-output";
            content_header.pack_end (clear_btn);

            content_toolbar.add_top_bar (content_header);

            var content_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);

            _alert_banner = new Adw.Banner ("");
            _alert_banner.button_label = "Dismiss";
            _alert_banner.revealed = false;
            _alert_banner.button_clicked.connect (() => {
                _alert_banner.revealed = false;
            });
            content_box.append (_alert_banner);

            _hud_bar = new HudBar ();
            _hud_revealer = new Gtk.Revealer ();
            _hud_revealer.transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN;
            _hud_revealer.reveal_child = true;
            _hud_revealer.child = _hud_bar;
            hud_toggle.bind_property (
                "active",
                _hud_revealer,
                "reveal-child",
                GLib.BindingFlags.BIDIRECTIONAL | GLib.BindingFlags.SYNC_CREATE
            );
            content_box.append (_hud_revealer);

            _chat_view = new ChatView ();
            _chat_view.starter_selected.connect ((prompt) => {
                _composer_buffer.set_text (prompt, -1);
                on_send_prompt ();
            });
            _chat_view.regenerate_requested.connect ((msg) => on_regenerate (msg));
            _chat_view.toast_requested.connect ((msg) => show_toast (msg));
            content_box.append (_chat_view);

            content_box.append (build_composer_card ());
            content_toolbar.content = content_box;

            return new Adw.NavigationPage (content_toolbar, "Chat");
        }

        private Gtk.Widget build_composer_card () {
            var container = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            container.add_css_class ("composer-container");

            var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            card.add_css_class ("composer-card");

            /* Multi-line TextView with Placeholder Overlay */
            var overlay = new Gtk.Overlay ();

            _composer_view = new Gtk.TextView ();
            _composer_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            _composer_view.accepts_tab = false;
            _composer_view.add_css_class ("composer-textview");
            _composer_buffer = _composer_view.buffer;

            _composer_placeholder = new Gtk.Label ("Message Valinor… (Enter to send, Shift+Enter for newline)");
            _composer_placeholder.xalign = 0;
            _composer_placeholder.valign = Gtk.Align.START;
            _composer_placeholder.can_target = false;
            _composer_placeholder.add_css_class ("composer-placeholder");

            _composer_buffer.changed.connect (() => {
                _composer_placeholder.visible = (_composer_buffer.get_char_count () == 0);
            });

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter) {
                    bool shift = (state & Gdk.ModifierType.SHIFT_MASK) != 0;
                    if (!shift) {
                        on_send_prompt ();
                        return true;
                    }
                }
                return false;
            });
            _composer_view.add_controller (key_ctrl);

            var text_scroll = new Gtk.ScrolledWindow ();
            text_scroll.propagate_natural_height = true;
            text_scroll.max_content_height = 160;
            text_scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            text_scroll.child = _composer_view;

            overlay.child = text_scroll;
            overlay.add_overlay (_composer_placeholder);
            card.append (overlay);

            /* Bottom Composer Action Bar */
            var actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);

            var attach_btn = new Gtk.Button.from_icon_name ("mail-attachment-symbolic");
            attach_btn.tooltip_text = "Attach text or code file context";
            attach_btn.add_css_class ("flat");
            attach_btn.clicked.connect (() => attach_file_context ());
            actions.append (attach_btn);

            var sys_btn = new Gtk.Button.from_icon_name ("document-edit-symbolic");
            sys_btn.tooltip_text = "System Prompt";
            sys_btn.add_css_class ("flat");
            sys_btn.clicked.connect (() => show_system_prompt_dialog ());
            actions.append (sys_btn);

            var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            spacer.hexpand = true;
            actions.append (spacer);

            _stop_btn = new Gtk.Button.from_icon_name ("media-playback-stop-symbolic");
            _stop_btn.tooltip_text = "Stop Generation";
            _stop_btn.add_css_class ("destructive-action");
            _stop_btn.add_css_class ("circular");
            _stop_btn.visible = false;
            _stop_btn.clicked.connect (() => {
                if (_gen_cancellable != null) {
                    _gen_cancellable.cancel ();
                }
            });
            actions.append (_stop_btn);

            _send_btn = new Gtk.Button.from_icon_name ("go-up-symbolic");
            _send_btn.tooltip_text = "Send Message (Enter)";
            _send_btn.add_css_class ("suggested-action");
            _send_btn.add_css_class ("circular");
            _send_btn.clicked.connect (() => on_send_prompt ());
            actions.append (_send_btn);

            card.append (actions);
            container.append (card);
            return container;
        }

        private void connect_signals () {
            _session_list.row_activated.connect ((row) => {
                var s = row.get_data<ChatSession> ("chat-session");
                if (s != null && s != _active_session && !_is_generating) {
                    select_session (s);
                }
            });

            _provider_dropdown.notify["selected"].connect (() => {
                uint idx = _provider_dropdown.selected;
                _provider_mgr.select_provider (idx);
                var p = _provider_mgr.active_provider;
                if (p != null) {
                    _engine_badge.label = short_engine_name (p);
                }
                if (_selected_model_path != null) {
                    load_selected_model (_selected_model_path);
                } else {
                    refresh_hud_stats ();
                }
            });

            _header_model_dropdown.notify["selected"].connect (() => {
                if (_updating_model_dropdown) {
                    return;
                }
                var mi = _header_model_dropdown.selected_item as ModelItem;
                if (mi != null && !mi.is_placeholder && mi.path != _selected_model_path) {
                    load_selected_model (mi.path);
                }
            });

            _provider_mgr.alert_raised.connect ((msg, is_error) => {
                show_banner (msg);
            });

            _telemetry_timer_id = GLib.Timeout.add_seconds (2, () => {
                refresh_hud_stats ();
                return GLib.Source.CONTINUE;
            });
        }

        private static string short_engine_name (Provider p) {
            switch (p.id) {
                case "sulimo-hybrid": return "Sulimo Hybrid";
                case "sulimo-cpu":    return "Sulimo CPU";
                case "sulimo-vk":     return "Sulimo Vulkan";
                case "ext-llamacpp":  return "llama.cpp";
                case "ext-colibri":   return "Colibrì";
                case "ext-airllm":    return "AirLLM";
                case "ext-ds4":       return "DS4";
                case "ext-unsloth":   return "Unsloth AI";
                default:              return p.display_name;
            }
        }

        private void create_new_session () {
            if (_is_generating) {
                return;
            }
            var session = new ChatSession ("session-%d".printf (_session_counter++));
            _session_store.insert (0, session);
            select_session (session);
            var first_row = _session_list.get_row_at_index (0);
            if (first_row != null) {
                _session_list.select_row (first_row);
            }
        }

        private void select_session (ChatSession session) {
            _active_session = session;
            _chat_view.set_session (session);
            sync_session_title ();
        }

        private void delete_session (ChatSession session) {
            if (_is_generating) {
                return;
            }
            uint n = _session_store.get_n_items ();
            if (n <= 1) {
                session.clear ();
                session.title = "New Chat";
                sync_session_title ();
                return;
            }
            for (uint i = 0; i < n; i++) {
                if (_session_store.get_item (i) == session) {
                    _session_store.remove (i);
                    break;
                }
            }
            if (_active_session == session) {
                var next = _session_store.get_item (0) as ChatSession;
                if (next != null) {
                    select_session (next);
                }
            }
        }

        private void sync_session_title () {
            if (_active_session != null) {
                _content_title.title = _active_session.title;
            }
            if (_selected_model_path != null) {
                var p = _provider_mgr.active_provider;
                string eng = (p != null) ? short_engine_name (p) : "Sulimo";
                _content_title.subtitle = "%s • %s".printf (
                    GLib.Path.get_basename (_selected_model_path),
                    eng
                );
            } else {
                _content_title.subtitle = "Select a GGUF model to begin";
            }
        }

        /**
         * Strict Lazy Initialization: present window first, then run HAL probe
         * and model directory scan in background via GLib.Task.
         */
        private void schedule_lazy_probe () {
            GLib.Idle.add (() => {
                var task = new GLib.Task (this, null, (obj, res) => {
                    try {
                        GLib.Value val;
                        if (((GLib.Task) res).propagate_value (out val)) {
                            var hw_res = val.get_object () as HwProbeResult;
                            if (hw_res != null && hw_res.ok) {
                                _hw_profile = hw_res.profile;
                                var active = _provider_mgr.active_provider;
                                string badge = (active != null) ? active.display_name : "Sulimo";
                                _hud_bar.update_from_hw (_hw_profile, badge);

                                if (_hw_profile.nvme_temp_mc >= 72000) {
                                    show_banner ("Thermal Warning: NVMe temperature %.1f °C exceeds 72 °C threshold."
                                        .printf ((double) _hw_profile.nvme_temp_mc / 1000.0));
                                }
                            }
                        }
                    } catch (GLib.Error e) {
                        /* HAL probe failure is non-fatal */
                    }
                    scan_models_async ();
                });

                task.run_in_thread ((t, src_obj, task_data, canc) => {
                    Sulimo.HwProfile prof = Sulimo.HwProfile ();
                    bool ok = (Sulimo.hal_probe (null, out prof) == 0);
                    var val = GLib.Value (typeof (HwProbeResult));
                    val.set_object (new HwProbeResult (prof, ok));
                    t.return_value (val);
                });
                return GLib.Source.REMOVE;
            });
        }

        private static void scan_dir_recursive (
            string dir_path,
            int depth,
            int max_depth,
            GLib.GenericArray<string> found,
            GLib.HashTable<string, bool> seen
        ) {
            if (!GLib.FileUtils.test (dir_path, GLib.FileTest.IS_DIR)) {
                return;
            }
            try {
                var dir = GLib.Dir.open (dir_path, 0);
                string? name = null;
                while ((name = dir.read_name ()) != null) {
                    if (name == "." || name == "..") {
                        continue;
                    }
                    string full = GLib.Path.build_filename (dir_path, name);
                    if (name.has_suffix (".gguf") && GLib.FileUtils.test (full, GLib.FileTest.IS_REGULAR)) {
                        if (!seen.contains (full)) {
                            seen.insert (full, true);
                            found.add (full);
                        }
                    } else if (depth < max_depth && GLib.FileUtils.test (full, GLib.FileTest.IS_DIR)) {
                        scan_dir_recursive (full, depth + 1, max_depth, found, seen);
                    }
                }
            } catch (GLib.FileError e) {
                /* Ignore unreadable directories */
            }
        }

        private void scan_models_async () {
            var task = new GLib.Task (this, null, (obj, res) => {
                _updating_model_dropdown = true;
                _model_store.remove_all ();

                GLib.GenericArray<string>? paths = null;
                try {
                    GLib.Value val;
                    if (((GLib.Task) res).propagate_value (out val)) {
                        var scan_res = val.get_object () as ModelScanResult;
                        if (scan_res != null) {
                            paths = scan_res.paths;
                        }
                    }
                } catch (GLib.Error e) {
                    /* Ignore scan error */
                }

                if (paths == null || paths.length == 0) {
                    _model_store.append (new ModelItem ("", true));
                } else {
                    for (uint i = 0; i < paths.length; i++) {
                        _model_store.append (new ModelItem (paths.get (i)));
                    }
                }
                _updating_model_dropdown = false;
            });

            task.run_in_thread ((t, src_obj, task_data, canc) => {
                var found = new GLib.GenericArray<string> ();
                var seen = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
                string home = GLib.Environment.get_home_dir ();
                string? snap_real_home = GLib.Environment.get_variable ("SNAP_REAL_HOME");
                string effective_home = (snap_real_home != null && snap_real_home.length > 0) ? snap_real_home : home;

                string[] flat_dirs = {
                    GLib.Path.build_filename (effective_home, "Models"),
                    GLib.Path.build_filename (home, "Models"),
                    GLib.Path.build_filename (GLib.Environment.get_user_data_dir (), "sulimo", "models"),
                    "/var/lib/sulimo/models"
                };
                foreach (unowned string dir_path in flat_dirs) {
                    scan_dir_recursive (dir_path, 0, 0, found, seen);
                }

                string hf_hub = GLib.Path.build_filename (effective_home, ".cache", "huggingface", "hub");
                scan_dir_recursive (hf_hub, 0, 3, found, seen);

                foreach (unowned string kp in load_known_model_paths ()) {
                    if (GLib.FileUtils.test (kp, GLib.FileTest.IS_REGULAR) && !seen.contains (kp)) {
                        seen.insert (kp, true);
                        found.add (kp);
                    }
                }

                var val = GLib.Value (typeof (ModelScanResult));
                val.set_object (new ModelScanResult ((owned) found));
                t.return_value (val);
            });
        }

        private void add_model_row (string path) {
            _updating_model_dropdown = true;
            uint n = _model_store.get_n_items ();
            if (n == 1) {
                var first = _model_store.get_item (0) as ModelItem;
                if (first != null && first.is_placeholder) {
                    _model_store.remove (0);
                    n = 0;
                }
            }
            for (uint i = 0; i < n; i++) {
                var item = _model_store.get_item (i) as ModelItem;
                if (item != null && item.path == path) {
                    _header_model_dropdown.selected = i;
                    _updating_model_dropdown = false;
                    return;
                }
            }
            _model_store.append (new ModelItem (path));
            _header_model_dropdown.selected = _model_store.get_n_items () - 1;
            _updating_model_dropdown = false;
        }

        private void open_model_dialog () {
            var dialog = new Gtk.FileDialog ();
            dialog.title = "Select GGUF Model";
            var filter = new Gtk.FileFilter ();
            filter.name = "GGUF Models (*.gguf)";
            filter.add_pattern ("*.gguf");
            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            filters.append (filter);
            dialog.filters = filters;

            dialog.open.begin (this, null, (obj, res) => {
                try {
                    var file = dialog.open.end (res);
                    if (file != null) {
                        string? path = file.get_path ();
                        if (path != null) {
                            remember_model_path (path);
                            add_model_row (path);
                            load_selected_model (path);
                        }
                    }
                } catch (GLib.Error e) {
                    if (!(e is Gtk.DialogError.DISMISSED)) {
                        show_toast ("Failed to open file: %s".printf (e.message));
                    }
                }
            });
        }

        private static string known_models_index_path () {
            return GLib.Path.build_filename (GLib.Environment.get_user_data_dir (), "valinor", "known_models.txt");
        }

        private static string[] load_known_model_paths () {
            string p = known_models_index_path ();
            if (!GLib.FileUtils.test (p, GLib.FileTest.IS_REGULAR)) {
                return {};
            }
            try {
                string contents;
                GLib.FileUtils.get_contents (p, out contents);
                var list = new GLib.GenericArray<string> ();
                foreach (unowned string line in contents.split ("\n")) {
                    string trimmed = line.strip ();
                    if (trimmed.length > 0) {
                        list.add (trimmed);
                    }
                }
                return list.data;
            } catch (GLib.Error e) {
                return {};
            }
        }

        private void remember_model_path (string model_path) {
            var existing = load_known_model_paths ();
            foreach (unowned string e in existing) {
                if (e == model_path) {
                    return;
                }
            }
            string p = known_models_index_path ();
            GLib.DirUtils.create_with_parents (GLib.Path.get_dirname (p), 0755);
            var sb = new GLib.StringBuilder ();
            foreach (unowned string e in existing) {
                sb.append (e);
                sb.append_c ('\n');
            }
            sb.append (model_path);
            sb.append_c ('\n');
            try {
                GLib.FileUtils.set_contents (p, sb.str);
            } catch (GLib.Error e) {
            }
        }

        private void show_model_manager () {
            var dlg = new ModelManagerDialog (_model_store, this);
            dlg.model_load_requested.connect ((path) => {
                remember_model_path (path);
                add_model_row (path);
                load_selected_model (path);
            });
            dlg.model_added.connect ((path) => {
                remember_model_path (path);
                add_model_row (path);
            });
            dlg.rescan_requested.connect (() => scan_models_async ());
            dlg.toast_requested.connect ((msg) => show_toast (msg));
            dlg.present (this);
        }

        private void load_selected_model (string path) {
            var provider = _provider_mgr.active_provider;
            if (provider == null) {
                return;
            }
            _selected_model_path = path;
            _content_title.subtitle = "Loading %s…".printf (GLib.Path.get_basename (path));

            provider.load_model_async.begin (path, _hw_profile, null, (obj, res) => {
                try {
                    provider.load_model_async.end (res);
                    sync_session_title ();
                    _provider_mgr.touch_activity ();
                    refresh_hud_stats ();
                    show_toast ("Loaded %s".printf (GLib.Path.get_basename (path)));
                } catch (GLib.Error e) {
                    _content_title.subtitle = "Load failed";
                    show_banner ("Engine Error (%s): %s".printf (provider.display_name, e.message));
                }
            });
        }

        private void on_send_prompt () {
            Gtk.TextIter start, end;
            _composer_buffer.get_bounds (out start, out end);
            string prompt = _composer_buffer.get_text (start, end, false).strip ();
            if (prompt == "" || _is_generating) {
                return;
            }
            var provider = _provider_mgr.active_provider;
            if (provider == null || !provider.is_loaded) {
                show_toast ("Select or load a GGUF model first.");
                return;
            }

            _composer_buffer.set_text ("", 0);

            var user_msg = new ChatMessage ("user", prompt);
            _active_session.add_message (user_msg);
            sync_session_title ();

            start_generation (prompt, provider);
        }

        private void on_regenerate (ChatMessage target_msg) {
            if (_is_generating) {
                return;
            }
            var provider = _provider_mgr.active_provider;
            if (provider == null || !provider.is_loaded) {
                show_toast ("Select or load a GGUF model first.");
                return;
            }

            uint n = _active_session.messages.get_n_items ();
            string? last_user_prompt = null;
            for (uint i = 0; i < n; i++) {
                var m = _active_session.messages.get_item (i) as ChatMessage;
                if (m == target_msg) {
                    break;
                }
                if (m != null && m.role == "user") {
                    last_user_prompt = m.content;
                }
            }
            if (last_user_prompt == null) {
                return;
            }
            _active_session.remove_from (target_msg);
            start_generation (last_user_prompt, provider);
        }

        private void start_generation (string prompt, Provider provider) {
            _provider_mgr.touch_activity ();

            string full_prompt = prompt;
            if (_active_session.system_prompt.strip () != "") {
                full_prompt = "[System]\n%s\n\n[User]\n%s".printf (
                    _active_session.system_prompt.strip (),
                    prompt
                );
            }

            string model_lbl = (_selected_model_path != null)
                ? GLib.Path.get_basename (_selected_model_path)
                : "Sulimo";
            _streaming_msg = new ChatMessage (
                "assistant",
                "",
                model_lbl,
                short_engine_name (provider)
            );
            _active_session.add_message (_streaming_msg);
            _stream_token_count = 0;

            _is_generating = true;
            _send_btn.visible = false;
            _stop_btn.visible = true;
            _gen_cancellable = new GLib.Cancellable ();
            start_60fps_flush_timer ();

            Sulimo.SamplerParams sp = Sulimo.SamplerParams ();
            sp.temperature = _temperature;
            sp.top_p = _top_p;
            sp.min_p = _min_p;
            sp.repeat_penalty = _repeat_penalty;
            sp.top_k = (int32) _top_k;
            sp.seed = _seed;

            provider.generate_stream_async.begin (
                full_prompt,
                sp,
                _gen_cancellable,
                (tok) => {
                    _batch_mutex.lock ();
                    _token_batch.append (tok);
                    _stream_token_count++;
                    _batch_mutex.unlock ();
                },
                (obj, res) => {
                    try {
                        provider.generate_stream_async.end (res);
                    } catch (GLib.Error e) {
                        if (!(e is GLib.IOError.CANCELLED)) {
                            show_banner ("Generation error: %s".printf (e.message));
                        }
                    }
                    _is_generating = false;
                    _send_btn.visible = true;
                    _stop_btn.visible = false;
                    _gen_cancellable = null;

                    var stats = provider.get_stats ();
                    if (_streaming_msg != null) {
                        _streaming_msg.update_stats (
                            _stream_token_count,
                            stats.perf.tok_per_sec,
                            stats.perf.ttft_ms
                        );
                    }
                    refresh_hud_stats ();
                }
            );
        }

        /**
         * 60fps Token Batching: flushes buffered tokens to ChatMessage synced to Gdk.FrameClock.
         */
        private void start_60fps_flush_timer () {
            if (_flush_tick_id != 0) {
                return;
            }
            _flush_tick_id = _chat_view.add_tick_callback ((widget, frame_clock) => {
                string chunk = "";
                _batch_mutex.lock ();
                if (_token_batch.len > 0) {
                    chunk = _token_batch.str;
                    _token_batch.truncate (0);
                }
                _batch_mutex.unlock ();

                if (chunk.length > 0 && _streaming_msg != null) {
                    _streaming_msg.append_stream_chunk (chunk);
                    _chat_view.scroll_to_bottom ();
                }

                if (!_is_generating && chunk.length == 0) {
                    _flush_tick_id = 0;
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
        }

        private void attach_file_context () {
            var dialog = new Gtk.FileDialog ();
            dialog.title = "Attach File Context";
            dialog.open.begin (this, null, (obj, res) => {
                try {
                    var file = dialog.open.end (res);
                    if (file != null) {
                        string? path = file.get_path ();
                        if (path != null) {
                            string contents;
                            size_t len;
                            GLib.FileUtils.get_contents (path, out contents, out len);
                            if (len > 65536) {
                                contents = contents.substring (0, 65536) + "\n… [truncated]";
                            }
                            string snippet = "[File: %s]\n```\n%s\n```\n\n".printf (
                                GLib.Path.get_basename (path),
                                contents
                            );
                            Gtk.TextIter end;
                            _composer_buffer.get_end_iter (out end);
                            _composer_buffer.insert (ref end, snippet, -1);
                            show_toast ("Attached %s".printf (GLib.Path.get_basename (path)));
                        }
                    }
                } catch (GLib.Error e) {
                    if (!(e is Gtk.DialogError.DISMISSED)) {
                        show_toast ("Could not read file: %s".printf (e.message));
                    }
                }
            });
        }

        private void show_system_prompt_dialog () {
            var dlg = new Adw.Dialog ();
            dlg.title = "System Prompt";
            dlg.content_width = 480;
            dlg.content_height = 320;

            var tv = new Adw.ToolbarView ();
            var hdr = new Adw.HeaderBar ();
            var save_btn = new Gtk.Button.with_label ("Done");
            save_btn.add_css_class ("suggested-action");
            hdr.pack_end (save_btn);
            tv.add_top_bar (hdr);

            var text_view = new Gtk.TextView ();
            text_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            text_view.margin_top = 12;
            text_view.margin_bottom = 12;
            text_view.margin_start = 12;
            text_view.margin_end = 12;
            text_view.buffer.set_text (_active_session.system_prompt, -1);

            var scroll = new Gtk.ScrolledWindow ();
            scroll.vexpand = true;
            scroll.child = text_view;
            tv.content = scroll;

            save_btn.clicked.connect (() => {
                Gtk.TextIter s, e;
                text_view.buffer.get_bounds (out s, out e);
                _active_session.system_prompt = text_view.buffer.get_text (s, e, false);
                dlg.close ();
                show_toast ("System prompt updated");
            });

            dlg.child = tv;
            dlg.present (this);
        }

        private void refresh_hud_stats () {
            var provider = _provider_mgr.active_provider;
            if (provider == null) {
                return;
            }
            var stats = provider.get_stats ();
            _hud_bar.update_from_stats (stats);
            _kv_status_label.label = "KV-Cache: %u tokens".printf (stats.cached_prefix_tokens);
            if (stats.thermal_throttled && stats.status_message != null) {
                show_banner (stats.status_message);
            }
        }

        private void on_clear_kv_cache () {
            var provider = _provider_mgr.active_provider as SulimoBaseProvider;
            if (provider != null && provider.is_loaded) {
                provider.clear_kv_cache ();
                refresh_hud_stats ();
                show_toast ("Prefix KV-Cache cleared.");
            }
        }

        private void show_preferences_dialog () {
            var prefs = new Adw.PreferencesDialog ();
            prefs.title = "Preferences";

            var page = new Adw.PreferencesPage ();
            page.title = "Inference";
            page.icon_name = "applications-system-symbolic";

            /* Appearance Group */
            var appearance_group = new Adw.PreferencesGroup ();
            appearance_group.title = "Appearance";
            var scheme_model = new Gtk.StringList ({ "System Default", "Light", "Dark" });
            var scheme_row = new Adw.ComboRow ();
            scheme_row.title = "Color Scheme";
            scheme_row.model = scheme_model;
            var style_mgr = Adw.StyleManager.get_default ();
            if (style_mgr.color_scheme == Adw.ColorScheme.FORCE_LIGHT) {
                scheme_row.selected = 1;
            } else if (style_mgr.color_scheme == Adw.ColorScheme.FORCE_DARK) {
                scheme_row.selected = 2;
            } else {
                scheme_row.selected = 0;
            }
            scheme_row.notify["selected"].connect (() => {
                if (scheme_row.selected == 1) {
                    style_mgr.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                } else if (scheme_row.selected == 2) {
                    style_mgr.color_scheme = Adw.ColorScheme.FORCE_DARK;
                } else {
                    style_mgr.color_scheme = Adw.ColorScheme.DEFAULT;
                }
            });
            appearance_group.add (scheme_row);
            page.add (appearance_group);

            /* Escape & as &amp; in Adw.PreferencesGroup titles */
            var engine_group = new Adw.PreferencesGroup ();
            engine_group.title = "Engine &amp; Memory";
            engine_group.description = "Deterministic lifecycle and DDR4 bandwidth discipline";

            var idle_row = new Adw.SpinRow.with_range (0, 3600, 30);
            idle_row.title = "Idle Unload Timeout (seconds)";
            idle_row.subtitle = "0 disables automatic unload";
            idle_row.value = (double) _provider_mgr.idle_timeout_seconds;
            idle_row.notify["value"].connect (() => {
                _provider_mgr.idle_timeout_seconds = (uint) idle_row.value;
            });
            engine_group.add (idle_row);
            page.add (engine_group);

            var sampler_group = new Adw.PreferencesGroup ();
            sampler_group.title = "Sampling &amp; Telemetry";

            var temp_row = new Adw.SpinRow.with_range (0.0, 2.0, 0.05);
            temp_row.title = "Temperature";
            temp_row.digits = 2;
            temp_row.value = (double) _temperature;
            temp_row.notify["value"].connect (() => {
                _temperature = (float) temp_row.value;
            });
            sampler_group.add (temp_row);

            var topp_row = new Adw.SpinRow.with_range (0.1, 1.0, 0.05);
            topp_row.title = "Top-P";
            topp_row.digits = 2;
            topp_row.value = (double) _top_p;
            topp_row.notify["value"].connect (() => {
                _top_p = (float) topp_row.value;
            });
            sampler_group.add (topp_row);

            var topk_row = new Adw.SpinRow.with_range (0, 200, 1);
            topk_row.title = "Top-K";
            topk_row.subtitle = "0 disables Top-K filtering";
            topk_row.digits = 0;
            topk_row.value = (double) _top_k;
            topk_row.notify["value"].connect (() => {
                _top_k = (int) topk_row.value;
            });
            sampler_group.add (topk_row);

            var minp_row = new Adw.SpinRow.with_range (0.0, 1.0, 0.01);
            minp_row.title = "Min-P";
            minp_row.digits = 2;
            minp_row.value = (double) _min_p;
            minp_row.notify["value"].connect (() => {
                _min_p = (float) minp_row.value;
            });
            sampler_group.add (minp_row);

            var rep_row = new Adw.SpinRow.with_range (1.0, 2.0, 0.05);
            rep_row.title = "Repeat Penalty";
            rep_row.digits = 2;
            rep_row.value = (double) _repeat_penalty;
            rep_row.notify["value"].connect (() => {
                _repeat_penalty = (float) rep_row.value;
            });
            sampler_group.add (rep_row);

            var seed_row = new Adw.SpinRow.with_range (0, 999999999, 1);
            seed_row.title = "RNG Seed";
            seed_row.digits = 0;
            seed_row.value = (double) _seed;
            seed_row.notify["value"].connect (() => {
                _seed = (uint64) seed_row.value;
            });
            sampler_group.add (seed_row);

            page.add (sampler_group);
            prefs.add (page);
            prefs.present (this);
        }

        private void show_shortcuts_dialog () {
            var dialog = new Adw.ShortcutsDialog ();

            var general = new Adw.ShortcutsSection ("General");
            general.add (new Adw.ShortcutsItem ("New Chat", "<Control>n"));
            general.add (new Adw.ShortcutsItem ("Toggle Sidebar", "F9"));
            general.add (new Adw.ShortcutsItem ("Open GGUF Model", "<Control>o"));
            general.add (new Adw.ShortcutsItem ("Clear Chat", "<Control>l"));
            general.add (new Adw.ShortcutsItem ("Preferences", "<Control>comma"));
            general.add (new Adw.ShortcutsItem ("Keyboard Shortcuts", "<Control>question"));
            dialog.add (general);

            dialog.present (this);
        }

        private void show_about_dialog () {
            var about = new Adw.AboutDialog ();
            about.application_name = "Valinor";
            about.application_icon = "io.github.antux912012.Valinor";
            about.version = "0.0.3";
            about.developer_name = "Arda-Tech";
            about.license_type = Gtk.License.GPL_3_0;
            about.comments = "Local AI powered by Sulimo";
            about.present (this);
        }

        private void show_banner (string message) {
            _alert_banner.title = message;
            _alert_banner.revealed = true;
        }

        private void show_toast (string message) {
            var toast = new Adw.Toast (message);
            toast.timeout = 3;
            _toast_overlay.add_toast (toast);
        }
    }
}
