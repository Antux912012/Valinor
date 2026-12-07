# Valinor (`v0.0.1`)

**Valinor** is a native GNU/Linux desktop application written in **Pure Vala + C11 + GTK4 / Libadwaita** (Nord palette) designed for instant cold-start (`< 150 ms`) and minimal memory footprint (`< 35 MB` idle).

By default, Valinor ships and integrates **[Sulimo](https://github.com/Antux912012/Sulimo)** as its zero-overhead in-process inference engine (CPU AVX2/AVX-VNNI, Lazy Vulkan ANV, Hybrid Pin+Stream, and MoE Sparse Expert Fetch), while also supporting external inference engines (`llama.cpp`, `Colibrì`, `AirLLM`, `DS4`, `Unsloth AI`) over lock-free SPSC shared memory IPC with `pidfd_open` and a 10-second heartbeat watchdog.

## Building

```bash
meson setup build --buildtype=release
ninja -C build
```
