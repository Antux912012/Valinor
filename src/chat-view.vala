namespace Valinor {
    public class ChatMessage : GLib.Object {
        public string role { get; set; default = "user"; }
        public string content { get; set; default = ""; }
        public string thinking { get; set; default = ""; }
        public string model_name { get; set; default = ""; }
        public string engine_name { get; set; default = ""; }
        public uint32 tokens { get; set; default = 0; }
        public double tok_per_sec { get; set; default = 0.0; }
        public double ttft_ms { get; set; default = 0.0; }

        private GLib.StringBuilder _raw_buf;

        public signal void stats_updated ();

        public ChatMessage (
            string role,
            string content = "",
            string model_name = "",
            string engine_name = ""
        ) {
            this.role = role;
            this.content = content;
            this.model_name = model_name;
            this.engine_name = engine_name;
            _raw_buf = new GLib.StringBuilder (content);
        }

        public void reset_stream () {
            _raw_buf.truncate (0);
            this.thinking = "";
            this.content = "";
            this.tokens = 0;
            this.tok_per_sec = 0.0;
            this.ttft_ms = 0.0;
            stats_updated ();
        }

        /**
         * Appends streamed text and extracts <think>...</think> reasoning blocks.
         */
        public void append_stream_chunk (string chunk) {
            if (chunk.length == 0) {
                return;
            }
            _raw_buf.append (chunk);
            string raw = _raw_buf.str;

            int open_idx = raw.index_of ("<think>");
            if (open_idx < 0) {
                this.content = raw;
                return;
            }

            string before = raw.substring (0, open_idx);
            int after_open = open_idx + 7;
            int close_idx = raw.index_of ("</think>", after_open);

            if (close_idx < 0) {
                this.thinking = raw.substring (after_open).strip ();
                this.content = before.strip ();
            } else {
                this.thinking = raw.substring (after_open, close_idx - after_open).strip ();
                string after = raw.substring (close_idx + 8);
                string combined = (before + after).strip ();
                this.content = combined;
            }
        }

        public void update_stats (uint32 tokens, double tok_per_sec, double ttft_ms) {
            this.tokens = tokens;
            this.tok_per_sec = tok_per_sec;
            this.ttft_ms = ttft_ms;
            stats_updated ();
        }
    }

    public class ChatSession : GLib.Object {
        public string id { get; private set; }
        public string title { get; set; default = "New Chat"; }
        public string system_prompt { get; set; default = ""; }
        public int64 updated_at { get; set; default = 0; }
        public GLib.ListStore messages { get; private set; }

        public ChatSession (string id, string title = "New Chat") {
            this.id = id;
            this.title = title;
            this.updated_at = GLib.get_real_time ();
            this.messages = new GLib.ListStore (typeof (ChatMessage));
        }

        public void add_message (ChatMessage msg) {
            this.messages.append (msg);
            this.updated_at = GLib.get_real_time ();
            if (msg.role == "user" && this.title == "New Chat") {
                string clean = msg.content.strip ().replace ("\n", " ");
                if (clean.length > 36) {
                    this.title = clean.substring (0, 36) + "…";
                } else if (clean.length > 0) {
                    this.title = clean;
                }
            }
        }

        public void clear () {
            this.messages.remove_all ();
            this.updated_at = GLib.get_real_time ();
        }

        public void remove_from (ChatMessage target) {
            uint n = this.messages.get_n_items ();
            for (uint i = 0; i < n; i++) {
                if (this.messages.get_item (i) == target) {
                    this.messages.splice (i, n - i, {});
                    this.updated_at = GLib.get_real_time ();
                    break;
                }
            }
        }
    }

    public class ChatMessageRow : Gtk.ListBoxRow {
        public ChatMessage message { get; private set; }

        private Gtk.Label _content_label;
        private Gtk.Expander? _think_expander = null;
        private Gtk.Label? _think_label = null;
        private Gtk.Label? _stats_label = null;
        private Gtk.Label? _badge_label = null;

        public signal void copy_clicked (string text);
        public signal void regenerate_clicked (ChatMessage msg);

        public ChatMessageRow (ChatMessage msg) {
            Object (
                activatable: false,
                selectable: false
            );
            this.message = msg;

            if (msg.role == "user") {
                build_user_row ();
            } else {
                build_assistant_row ();
            }

            sync_content ();
            sync_thinking ();
            sync_stats ();

            msg.notify["content"].connect (() => sync_content ());
            msg.notify["thinking"].connect (() => sync_thinking ());
            msg.stats_updated.connect (() => sync_stats ());
        }

        private void build_user_row () {
            var outer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            outer.halign = Gtk.Align.END;
            outer.add_css_class ("chat-msg-user");

            _content_label = new Gtk.Label ("");
            _content_label.wrap = true;
            _content_label.wrap_mode = Pango.WrapMode.WORD_CHAR;
            _content_label.selectable = true;
            _content_label.xalign = 0;
            _content_label.hexpand = true;
            outer.append (_content_label);

            var copy_btn = new Gtk.Button.from_icon_name ("edit-copy-symbolic");
            copy_btn.tooltip_text = "Copy message";
            copy_btn.add_css_class ("flat");
            copy_btn.valign = Gtk.Align.START;
            copy_btn.clicked.connect (() => copy_clicked (message.content));
            outer.append (copy_btn);

            this.child = outer;
        }

        private void build_assistant_row () {
            var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            card.halign = Gtk.Align.FILL;
            card.hexpand = true;
            card.add_css_class ("chat-msg-assistant");

            /* Header: Avatar + Model & Engine Pill */
            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var avatar = new Gtk.Image.from_icon_name ("io.github.antux912012.Valinor");
            avatar.pixel_size = 20;
            header.append (avatar);

            string badge_text = (message.model_name != "") ? message.model_name : "Sulimo";
            if (message.engine_name != "") {
                badge_text = "%s • %s".printf (badge_text, message.engine_name);
            }
            _badge_label = new Gtk.Label (badge_text);
            _badge_label.add_css_class ("model-pill");
            _badge_label.ellipsize = Pango.EllipsizeMode.END;
            header.append (_badge_label);
            card.append (header);

            /* Collapsible <think>...</think> Reasoning Block */
            _think_expander = new Gtk.Expander ("Reasoning");
            _think_expander.add_css_class ("thinking-expander");
            _think_expander.visible = false;
            _think_expander.expanded = false;

            _think_label = new Gtk.Label ("");
            _think_label.wrap = true;
            _think_label.wrap_mode = Pango.WrapMode.WORD_CHAR;
            _think_label.selectable = true;
            _think_label.xalign = 0;
            _think_label.add_css_class ("dim-label");
            _think_label.margin_top = 4;
            _think_expander.child = _think_label;
            card.append (_think_expander);

            /* Main Response Label */
            _content_label = new Gtk.Label ("");
            _content_label.wrap = true;
            _content_label.wrap_mode = Pango.WrapMode.WORD_CHAR;
            _content_label.selectable = true;
            _content_label.xalign = 0;
            _content_label.hexpand = true;
            card.append (_content_label);

            /* Footer: Token/Speed Stats + Copy & Regenerate Actions */
            var footer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            _stats_label = new Gtk.Label ("");
            _stats_label.xalign = 0;
            _stats_label.hexpand = true;
            _stats_label.add_css_class ("msg-meta-footer");
            footer.append (_stats_label);

            var copy_btn = new Gtk.Button.from_icon_name ("edit-copy-symbolic");
            copy_btn.tooltip_text = "Copy response";
            copy_btn.add_css_class ("flat");
            copy_btn.clicked.connect (() => copy_clicked (message.content));
            footer.append (copy_btn);

            var regen_btn = new Gtk.Button.from_icon_name ("view-refresh-symbolic");
            regen_btn.tooltip_text = "Regenerate response";
            regen_btn.add_css_class ("flat");
            regen_btn.clicked.connect (() => regenerate_clicked (message));
            footer.append (regen_btn);

            card.append (footer);
            this.child = card;
        }

        private void sync_content () {
            string text = message.content;
            if (message.role == "assistant" && text == "" && message.thinking == "") {
                _content_label.label = "Thinking…";
                _content_label.add_css_class ("dim-label");
            } else {
                _content_label.remove_css_class ("dim-label");
                _content_label.label = text;
            }
        }

        private void sync_thinking () {
            if (_think_expander == null || _think_label == null) {
                return;
            }
            bool has_think = (message.thinking.length > 0);
            _think_expander.visible = has_think;
            if (has_think) {
                _think_label.label = message.thinking;
            }
        }

        private void sync_stats () {
            if (_stats_label == null) {
                return;
            }
            if (message.tokens == 0 && message.tok_per_sec <= 0.0 && message.ttft_ms <= 0.0) {
                _stats_label.label = "";
                return;
            }
            _stats_label.label = "%u tokens • %.1f tok/s • TTFT %.0f ms".printf (
                message.tokens,
                message.tok_per_sec,
                message.ttft_ms
            );
        }
    }

    public class WelcomeView : Gtk.Box {
        public signal void starter_selected (string prompt);

        public WelcomeView () {
            Object (
                orientation: Gtk.Orientation.VERTICAL,
                spacing: 12,
                vexpand: true,
                hexpand: true
            );

            var status = new Adw.StatusPage ();
            status.icon_name = "io.github.antux912012.Valinor";
            status.title = "Valinor";
            status.description = "Local AI powered by Sulimo";
            status.vexpand = true;

            var chips_box = new Gtk.FlowBox ();
            chips_box.selection_mode = Gtk.SelectionMode.NONE;
            chips_box.halign = Gtk.Align.CENTER;
            chips_box.homogeneous = false;
            chips_box.row_spacing = 8;
            chips_box.column_spacing = 8;
            chips_box.max_children_per_line = 3;

            string[] starters = {
                "Explain DDR4 Anti-4K nibble-splitting",
                "Write a Vala + GTK4 async file reader",
                "Compare MoE sparse fetch vs layer pinning"
            };

            foreach (unowned string s in starters) {
                string prompt_text = s;
                var chip = new Gtk.Button.with_label (prompt_text);
                chip.add_css_class ("starter-chip");
                chip.clicked.connect (() => starter_selected (prompt_text));
                chips_box.insert (chip, -1);
            }

            status.child = chips_box;
            append (status);
        }
    }

    public class ChatView : Gtk.Box {
        private Gtk.Stack _stack;
        private WelcomeView _welcome_view;
        private Gtk.ScrolledWindow _scroll;
        private Gtk.ListBox _list_box;
        private ChatSession? _session = null;
        private ulong _items_changed_id = 0;

        public signal void starter_selected (string prompt);
        public signal void regenerate_requested (ChatMessage msg);
        public signal void toast_requested (string message);

        public ChatView () {
            Object (
                orientation: Gtk.Orientation.VERTICAL,
                spacing: 0,
                vexpand: true,
                hexpand: true
            );

            _stack = new Gtk.Stack ();
            _stack.transition_type = Gtk.StackTransitionType.CROSSFADE;
            _stack.transition_duration = 160;
            _stack.vexpand = true;

            _welcome_view = new WelcomeView ();
            _welcome_view.starter_selected.connect ((prompt) => starter_selected (prompt));
            _stack.add_named (_welcome_view, "welcome");

            _list_box = new Gtk.ListBox ();
            _list_box.selection_mode = Gtk.SelectionMode.NONE;
            _list_box.add_css_class ("chat-list");

            _scroll = new Gtk.ScrolledWindow ();
            _scroll.vexpand = true;
            _scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            _scroll.add_css_class ("chat-scroll");
            _scroll.child = _list_box;
            _stack.add_named (_scroll, "messages");

            append (_stack);
        }

        public void set_session (ChatSession session) {
            if (_session != null && _items_changed_id != 0) {
                _session.messages.disconnect (_items_changed_id);
                _items_changed_id = 0;
            }

            _session = session;
            _list_box.bind_model (session.messages, (item) => {
                var msg = (ChatMessage) item;
                var row = new ChatMessageRow (msg);
                row.copy_clicked.connect ((text) => {
                    var display = Gdk.Display.get_default ();
                    if (display != null) {
                        display.get_clipboard ().set_text (text);
                        toast_requested ("Copied to clipboard");
                    }
                });
                row.regenerate_clicked.connect ((m) => regenerate_requested (m));
                return row;
            });

            _items_changed_id = session.messages.items_changed.connect ((pos, removed, added) => {
                update_visible_page ();
                if (added > 0) {
                    scroll_to_bottom ();
                }
            });

            update_visible_page ();
            scroll_to_bottom ();
        }

        private void update_visible_page () {
            if (_session == null || _session.messages.get_n_items () == 0) {
                _stack.visible_child_name = "welcome";
            } else {
                _stack.visible_child_name = "messages";
            }
        }

        public void scroll_to_bottom () {
            var adj = _scroll.vadjustment;
            bool near_bottom = (adj.value + adj.page_size >= adj.upper - 80.0) || (adj.upper <= adj.page_size);
            if (!near_bottom) {
                return;
            }
            GLib.Idle.add (() => {
                var a = _scroll.vadjustment;
                a.value = double.max (0.0, a.upper - a.page_size);
                return GLib.Source.REMOVE;
            });
        }
    }
}
