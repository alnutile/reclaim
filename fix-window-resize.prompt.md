# Prompt: make a Tauri app's window resizable

Copy everything below the line into Claude Code (or your agent) with that other
app's project open.

---

This is a Tauri (v1 or v2) desktop app and its main window won't resize — I can't
drag the edges/corners to change its size. Please find out why and fix it, then
verify. Work through this in order:

1. **Config.** Open the Tauri config (`src-tauri/tauri.conf.json`, or
   `tauri.conf.json5` / `Tauri.toml`). Find the window definition (under
   `app.windows` in v2, or `tauri.windows` in v1). Check for and fix:
   - `"resizable": false` → set it to `true` (this is the most common cause).
   - `"maxWidth"`/`"maxHeight"` pinned equal to `"width"`/`"height"`, or equal to
     `minWidth`/`minHeight` — that locks the size. Remove the max constraints (or
     widen them) unless there's a real reason for them.
   - `"decorations": false` — without decorations there's no OS title bar/resize
     chrome; if the app wants a custom/frameless look, keep decorations but note
     that frameless windows need `"resizable": true` AND the OS still allows edge
     resize; if it's fully custom, that's a separate concern — tell me.
   - A sensible floor so it can't collapse: e.g. `"minWidth": 900,
     "minHeight": 640` (adjust to the app's layout).

2. **Programmatic window creation.** Grep the Rust for a window built in code,
   which overrides the config:
   - v2: `WebviewWindowBuilder` / `WindowBuilder` — look for `.resizable(false)`
     and change to `.resizable(true)` (or delete the call, since true is default).
   - v1: `tauri::WindowBuilder` — same `.resizable(false)` check.
   - Also check any `window.set_resizable(false)` calls at runtime, and JS calls
     like `getCurrentWindow().setResizable(false)` /
     `appWindow.setResizable(false)` in the frontend.
   Search: `grep -rn "resizable\|set_resizable\|setResizable\|maxWidth\|maxHeight" src-tauri src`

3. **Rebuild and verify.** Run `npm run tauri dev` (or the project's dev command),
   then actually drag a window corner and confirm it resizes smoothly and the
   layout reflows. Report what the root cause was.

For reference, a known-good resizable window config looks like:

```json
{
  "title": "My App",
  "width": 1120,
  "height": 780,
  "minWidth": 920,
  "minHeight": 660,
  "resizable": true
}
```

Note: `resizable` defaults to `true` in Tauri, so a window that won't resize
almost always has it explicitly set to `false` somewhere, or has max dimensions
locking it. Please tell me which one it was.
