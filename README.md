# Valinor

**Valinor** is a fast, minimal-footprint **GTK4 / Libadwaita** desktop application written in **Pure Vala** (Nord palette) for running local LLMs across multiple inference engines.

By default, Valinor ships and orchestrates **[Sulimo](https://github.com/Antux912012/Sulimo)** (`v0.4.0`) in-process with zero IPC overhead, while also supporting external isolated engines (`llama.cpp`, `Colibrì`, `AirLLM`, `DS4`, `Unsloth AI`) over lock-free SPSC shared memory IPC supervised by `pidfd_open` and a 10-second heartbeat watchdog.

---

## Screenshots

| Welcome & Live Hardware HUD | Chat (`Elrond-mini-test-llm`) | Model Manager |
| :---: | :---: | :---: |
| ![Valinor Welcome](docs/screenshots/valinor-welcome.png) | ![Valinor Chat](docs/screenshots/valinor-chat-elrond.png) | ![Valinor Model Manager](docs/screenshots/valinor-model-manager.png) |

---

## Highlights

- **Instant Cold-Start & Low Memory**: Window renders immediately (`< 150 ms`) with lazy background `GLib.Task` hardware probing and model scanning; `< 35 MB` idle RSS.
- **60fps Frame-Clock Streaming**: Token output is batched and flushed via `Gtk.Widget.add_tick_callback` synced to `Gdk.FrameClock` with persistent `Gtk.TextMark` smart auto-scrolling.
- **Live Hardware, DDR4 & Storage HUD Bar**: Real-time pills for active engine (`CPU`, `Vulkan ANV`, `Hybrid Pin+Stream`, `External SPSC`), DRAM topology (`DDR4 UDIMM Dual` / `SODIMM Single`), filesystem (`EXT4` / `BTRFS`), NVMe temperature / RAPL watts, RAM RSS, `tok/s`, and `TTFT`.
- **Model Discovery & One-Click Optimizer**: Scans `~/Models`, `$XDG_DATA_HOME/sulimo/models`, and `~/.cache/huggingface/hub` (plus `SNAP_REAL_HOME` in Snap sandboxes), and invokes `sulimo-opt repack` asynchronously with `GCancellable` abort support.
- **Prefix KV-Cache & Full Sampler Controls**: Exposes `Temperature`, `Top-P`, `Top-K`, `Min-P`, `Repeat Penalty`, `Seed`, idle auto-unload timeout, and NVMe thermal guard threshold in `Adw.PreferencesDialog`.

---

## Installation

### Snapcraft (Ubuntu / Snap-enabled Linux)
```bash
sudo snap install valinor
```

### Debian / Ubuntu (`.deb`)
Download `valinor_0.0.3_amd64.deb` from [GitHub Releases](https://github.com/Antux912012/Valinor/releases) and install:
```bash
sudo apt install ./valinor_0.0.3_amd64.deb
```

### Flatpak (Flatpark)
Manifest provided at [`packaging/flatpak/io.github.antux912012.Valinor.yml`](packaging/flatpak/io.github.antux912012.Valinor.yml) targeting `org.gnome.Platform` `'50'` with XDG Portal, `dconf`, and `/dev/dri` access.

---

## Supported Backends (`Valinor.Provider`)

| Provider ID | Mode | Description |
| :--- | :--- | :--- |
| `sulimo-cpu` | In-Process | Sulimo AVX2 Anti-4K Nibble-Split / AVX-VNNI + DDR4 Bandwidth Cap |
| `sulimo-vk` | In-Process | Lazy `dlopen` Mesa ANV Vulkan 1.3 (gated on Intel Gen 11–12+) |
| `sulimo-hybrid` | In-Process | Hybrid Partial-Layer Pinning (`mlock` + `io_uring`/`preadv2` streaming) + MoE Sparse Fetch |
| `llama-cpp` | External SPSC | `llama-server` worker supervised via dual-ring SPSC + `pidfd_open` + 10s Watchdog |
| `colibri` | External SPSC | `colibri-worker` legacy-CPU optimized backend |
| `airllm` | External SPSC | `airllm-worker` layer-streaming backend |
| `ds4` | External SPSC | `ds4-worker` distributed/quantized backend |
| `unsloth` | External SPSC | `unsloth-worker` fine-tuned model runtime |

---

## Building from Source

Valinor automatically pulls **Sulimo** (`v0.4.0`) as a Meson subproject via [`subprojects/sulimo.wrap`](subprojects/sulimo.wrap).

```bash
meson setup build --buildtype=release
ninja -C build
```

To build a `.deb` package:
```bash
./packaging/build_deb.sh
```

---

## Documentation

- [Valinor Architecture & GTK4 Design](docs/ARCHITECTURE.md)
- [External Engines & Sandbox Guide (Snap / Flatpak)](docs/EXTERNAL_ENGINES.md)

## License

GPL-3.0-or-later — see [LICENSE](LICENSE).

---

<p align="center">
  <a href="https://lounge.ai/@antux912012"><img src="https://lounge.ai/api/badge/antux912012" alt="Antonio De Gaetano on AI Lounge" height="28"></a>
</p>
