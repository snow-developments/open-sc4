# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Open source reimplementation of SimCity 4, written in D. It renders through WebGPU into a GLFW window.

## Commands

```sh
dub build --compiler=ldc2   # builds GLFW first (preBuildCommands), then ./open-sc4
dub run --compiler=ldc2     # `-- --list` prints every image record and exits
dub test --compiler=ldc2    # made-up files, plus the real game when one is found
```

- There is no CI workflow or lint configuration. The CI and coverage badges in `README.md` point at `dbpf-d`, not this repository.
- D has no built-in single-test filter. For a module with no package dependencies, `ldc2 -unittest -main -run source/<module>.d`.
- A build needs LDC (`wgpu-d` rejects GDC and DMD) and `dub`, plus `make`, `cmake`, `curl`, `unzip` and the X11 development files, and access to `code.dlang.org` for packages.
- `dub.selections.json` (ignored by Git) points at sibling checkouts that must exist before building: `../wgpu-d` on `upgrade/wgpu-latest` (wgpu-native 29), `../dbpf-d` on `dbpf/render-images`, and `../nfde-d` with its Linux build fix.

## Plans

Plans live in `.agents/plans/`, named `YYYY-MM-DD-<slug>.md`. Each starts with YAML frontmatter holding `type:` (such as `plan`, `design` or `report`), `status:` (`draft`, `wip`, `testing` or `done`) and `approval:` (`"pending"`, `true` or `false`). Do not put a status line in the body. Implement a plan only when `approval: true`.

## Architecture

- `source/app.d`: entry point. `main` finds the game folder and lists its images; `App` shows one at a time, composing each frame on the CPU and copying it to the surface.
- `source/game.d`: finds the game folder (`OPEN_SC4_GAME_DIR`, the settings file, Steam, a folder dialog, then the terminal).
- `source/assets.d`, `source/decode.d`, `source/loader.d`: list the FSH and PNG records, turn one into RGBA8, and decode neighbors in the background. Some records under the PNG type ID are FSH textures.
- `source/view.d`: fit, zoom, checkerboard and frame composition. `source/testing.d`: made-up files for tests.
- `source/window.d` (module `sc4.window`): abstract `Window` owning the GLFW window, the per-platform surface (X11, Win32, Metal through the Objective-C runtime) and the event loop. Resizes are queued in `futureTasks` and applied between frames, so the surface is never reconfigured while commands are being recorded.
- `source/tgi.d`: enums of known DBPF Type, Group and Instance IDs, the keys that address records in SC4 data files. Sources are the SC4D Encyclopedia links in its doc comments.
- `dbpf` (DBPF, FSH and QFS) and `wgpu-d` (WebGPU bindings) are external packages. `dub.json` pins `dbpf` to a branch (`~windows`) that cannot be imported until the `dbpf/render-images` layout fix reaches it.

GLFW is not a system package: `subprojects/glfw.Makefile` downloads and builds it into `subprojects/glfw/` (git-ignored), and `dub.json` links it statically (`bindbc-glfw` `staticBC`, `GLFW_33`). The few GLFW native functions that `bindbc-glfw` mistypes are redeclared in `window.d`.

## Style

`.editorconfig`: 2-space indent, LF, tabs in Makefiles.

Do I/O-bound work such as indexing with asynchronous I/O (`vibe-core`), and parallel work with `std.parallelism`. Check code.dlang.org and the D docs and forums with the search tools before choosing a library or primitive.

## Working Agreements

- Leave every change uncommitted in this checkout. Chance commits, pushes and opens pull requests.
- Before writing a plan, look up what the repo, files and web can answer, then settle each open decision with Chance through the question tool, one decision per question.
- Point Chance to a plan by its file path. Plan text stays in the file, out of chat.
