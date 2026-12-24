# Converged Native UI Engine

Minimal, dynamic-UI-focused native runtime for **Converged** on **Revolution OS** (Zig 0.17 + `zRun` + `RutineSet`).

Designed strictly for the **Converged UI Profile** (React-like dynamic UI, Flexbox + Absolute + Inline Text, Canvas 2D, Events) rather than legacy web browsing.

## Modules

- `src/render/dom.zig`: Flat SoA `DomTree` (`NodeId: u32`) with programmatic DOM mutations and minimal HTML shell parsing.
- `src/render/css.zig`: CSS rule parser (`tag`, `.class`, `#id`, `>`, `:hover`, `:active`, `:disabled`), specificity cascade, and inline styles -> `ComputedStyle`.
- `src/render/layout.zig`: Flex Row, Flex Column, Absolute Position, Inline Text layout + pointer hit-testing.
- `src/render/font.zig`: Built-in 8x8 / 8x16 bitmap font (zero external dependencies).
- `src/render/paint.zig`: Flat `DisplayList`, Canvas 2D pixel surface, Software 2D RGBA32 rasterizer, and `.ppm` frame dump.
- `src/runtime/script.zig`: `zRun` JS integration (`document.createElement`, `getElementById`, `appendChild`, `textContent`, `style`, `addEventListener`, `canvas.getContext("2d")`) via `__host` plugin bridge.
- `src/runtime/rutines.zig`: Revolution `rt.RutineSet` services (`ui_dom`, `ui_paint`, `display_driver`, `input_driver`) communicating via IPC command rings and memory block descriptors.

## Running Tests

```bash
zig build test
```
