# Valinor Architecture & GTK4 Engineering

## 1. Startup & Concurrency Model

1. **Lazy Initialization (`main.vala`, `window.vala`)**
   - `Application.activate()` creates and presents `Valinor.Window` (`Adw.ApplicationWindow`) immediately, applying `Adw.ColorScheme.FORCE_DARK` and loading `/io/github/antux912012/Valinor/style-nord.css` from GResource.
   - `schedule_lazy_probe()` and `scan_models_async()` run on background `GLib.Task` worker threads and return immutable `HwProbeResult` / `ModelScanResult` objects via `Task.return_value()` to the GTK main thread.

2. **60fps Streaming Pipeline (`window.vala`, `provider.vala`)**
   - `SulimoBaseProvider.generate_stream_async()` runs token generation on a dedicated `GLib.Thread` and batches token chunks to the main loop via `GLib.MainContext.default().invoke()`.
   - `Window` appends incoming chunks into a thread-safe `_batch_buffer` and flushes them in `_output_view.add_tick_callback()` synced to `Gdk.FrameClock`.
   - Scrolling uses a persistent `Gtk.TextMark` (`_end_mark`) and `scroll_to_mark()` only when the user is already pinned at the bottom of the `Gtk.ScrolledWindow`.

3. **HUD & Resource Governance (`hud-bar.vala`, `provider.vala`)**
   - `ProviderStats` is a stack/value `struct` (zero `GObject` allocation per poll).
   - `HudBar` caches pill strings and CSS state classes, avoiding redundant `notify::label` emissions.
   - `ProviderManager` enforces deterministic `unload()` on provider switches and idle timeouts.
