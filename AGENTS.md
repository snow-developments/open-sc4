# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Open source reimplementation of SimCity 4, written in D. It renders through WebGPU into a GLFW window.

## Commands

```sh
dub build   # builds GLFW first (preBuildCommands), then ./open-sc4
dub run
dub test    # open-sc4 itself has no unittest blocks yet
```

- There is no CI workflow or lint configuration. The CI and coverage badges in `README.md` point at `dbpf-d`, not this repository.
- D has no built-in single-test filter. For a module with no package dependencies, `ldc2 -unittest -main -run source/<module>.d`.
- A build needs LDC (`wgpu-d` rejects GDC and DMD) and `dub`, plus `make`, `cmake`, `curl`, `unzip` and the X11 development files, and access to `code.dlang.org` for packages.
- `dub.selections.json` points `wgpu-d` at a sibling checkout, `../wgpu-d`, on its `upgrade/wgpu-latest` branch (wgpu-native 29). Clone it before building.

## Architecture

- `source/app.d`: entry point. `App` creates the WebGPU instance and `main` requests the adapter and device. `App` implements `initialize`, `resizeRenderTarget` and `render`; `render` currently only clears the frame to black.
- `source/window.d` (module `sc4.window`): abstract `Window` owning the GLFW window, the per-platform surface (X11, Win32, Metal through the Objective-C runtime) and the event loop. Resizes are queued in `futureTasks` and applied between frames, so the surface is never reconfigured while commands are being recorded.
- `source/tgi.d`: enums of known DBPF Type, Group and Instance IDs, the keys that address records in SC4 data files. Sources are the SC4D Encyclopedia links in its doc comments.
- `dbpf` (DBPF file parsing, not imported yet) and `wgpu-d` (WebGPU bindings) are external packages. `dbpf` is pinned to a branch (`~windows`), so its API can move without a change here.

GLFW is not a system package: `subprojects/glfw.Makefile` downloads and builds it into `subprojects/glfw/` (git-ignored), and `dub.json` links it statically (`bindbc-glfw` `staticBC`, `GLFW_33`). The few GLFW native functions that `bindbc-glfw` mistypes are redeclared in `window.d`.

## Known Breakage

Delete each entry once it is fixed.

- `source/tgi.d`: the `fireworks,Riots,...` line declares eight separate members, of which only `JetEffects` gets the written value. It compiles.

## Style

`.editorconfig`: 2-space indent, LF, tabs in Makefiles.
