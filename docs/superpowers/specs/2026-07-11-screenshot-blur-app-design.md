# Screenshot App with Selective Blur — Design

Date: 2026-07-11

## Summary

A Windows desktop screenshot tool, similar to Lightshot, with a region-selection
capture flow, an in-selection blur tool for redacting parts of the screenshot,
and Copy-to-clipboard / Save actions. Save location defaults to
`Documents\screen` and is user-configurable.

## Tech stack

- **Platform**: Windows only.
- **Framework**: C# / .NET 8, WPF.
- **Distribution**: published as a self-contained single `.exe` (no separate
  .NET runtime install required).
- **Tray icon**: `Hardcodet.NotifyIcon.Wpf` (NuGet) — WPF has no built-in tray
  icon support.
- **Screen capture**: `System.Drawing.Graphics.CopyFromScreen` (GDI). Captures
  the full virtual desktop (bounding box of all monitors) as a single bitmap.
- **Global hotkey**: Win32 `RegisterHotKey` via P/Invoke, received on a hidden
  message-only window (`WM_HOTKEY`).

Rejected alternative: `Windows.Graphics.Capture` (WinRT). Newer/GPU-accelerated,
but needs package identity/manifest workarounds for a plain .exe and offers no
benefit for this use case.

## Architecture

The app has no visible main window at startup:

1. On launch: registers the global hotkey `Ctrl+Shift+S` and shows a tray icon.
2. Tray icon context menu: **New Capture**, **Settings**, **Exit**.
   - "New Capture" exists as a fallback trigger in case the hotkey fails to
     register (e.g. already claimed by another app) or is otherwise
     unavailable.
3. On hotkey press (or "New Capture"): capture the full virtual desktop into a
   bitmap, then open a full-virtual-desktop, borderless, topmost, transparent
   overlay window rendering that frozen bitmap, dimmed.

## Capture & selection flow

1. Overlay opens, frozen screenshot shown dimmed (semi-transparent black over
   the frozen image) across all monitors, as one continuous virtual canvas.
2. User drags a rectangle with the mouse. The dragged rectangle shows the
   **undimmed** (crisp) frozen screenshot beneath it, with a thin border.
   Width/height is shown near the cursor while dragging.
3. The user may redraw the rectangle freely before releasing the mouse.
4. On mouse-up, the region locks in as the capture region. A small floating
   toolbar appears near the selection with: **Blur**, **Copy**, **Save**,
   **Cancel** (✕).
5. `Esc` at any point cancels the capture and closes the overlay with no
   clipboard/disk writes.

## Blur tool

- Clicking **Blur** arms "blur box" mode. The user drags a rectangle *inside*
  the locked capture region to mark an area to blur. Blur mode stays armed
  until another toolbar button is clicked, so multiple blur boxes can be added
  in sequence.
- Each blur box applies a Gaussian blur with a sensible default radius,
  requiring no extra input to be usable immediately.
- Hovering a placed blur box reveals: a scroll/±  control to adjust blur
  strength (radius), a drag handle to reposition/resize it, and a small ✕ to
  remove it.
- Implementation: blur boxes are tracked as region + radius. At export time
  (Copy or Save), each box's area is cropped from the captured bitmap, blurred
  (pure-C# box/Gaussian blur approximation — no extra native dependencies),
  and composited back before flattening the final image.

## Copy / Save actions

- **Copy**: composite capture region + blur boxes into a final bitmap, write
  it to the Windows clipboard as an image (`Clipboard.SetImage`). Overlay
  closes immediately. Toast confirms "Copied to clipboard."
- **Save**: composite the same final bitmap, write as PNG to the configured
  save folder using filename `screenshot_yyyy-MM-dd_HHmmss.png`. Create the
  folder if missing. If the "Copy file path on save" setting is enabled
  (default: on), also write the full saved file path to the Windows
  clipboard as text (`Clipboard.SetText`), replacing the file write's
  intended purpose of the clipboard slot — this is a text copy, not an
  image copy, and is independent of the **Copy** button's image-to-clipboard
  behavior. Overlay closes immediately. Toast confirms "Saved to `<path>`"
  (unchanged wording regardless of whether the path was also copied).
- **Cancel** / `Esc`: discard everything, no clipboard/disk write.

## Settings

- Tray icon → **Settings** opens a small WPF window containing:
  - Save folder: textbox + "Browse…" folder picker button, defaulting to
    `Documents\screen` on first run.
  - "Copy file path to clipboard after saving" checkbox, checked (on) by
    default.
  - Save / Cancel buttons.
- The hotkey (`Ctrl+Shift+S`) is fixed for now, not user-configurable.
- Config persisted as JSON at `%AppData%\ScreenBlur\settings.json`, e.g.:
  ```json
  { "SaveFolder": "C:\\Users\\<user>\\Documents\\screen", "CopyPathOnSave": true }
  ```
  Loaded on startup; if the file is missing, the default folder and
  `CopyPathOnSave: true` are used and the file is created with those
  defaults.

## Error handling

- Save folder inaccessible/unwritable at save time: toast with an error
  message; overlay stays open so the user can retry Save or use Copy instead.
- Clipboard access fails (e.g. locked by another app): toast with an error
  message; overlay stays open for retry.
- Global hotkey fails to register at startup (e.g. claimed by another app):
  tray balloon notification explains the conflict; app remains usable via the
  "New Capture" tray menu item.

## Testing

Automated unit tests cover logic that doesn't require a live display/session:

- Blur compositing: given a bitmap and a region, verify pixel changes are
  confined to the specified box.
- Settings load/save/defaulting behavior.
- Filename generation.

Everything requiring a live Windows session (capture accuracy across
monitors, hotkey registration, overlay drag interaction, clipboard/save
round-trip) is verified manually after implementation.

## Out of scope (for this iteration)

- Cross-platform support (macOS/Linux).
- Configurable/rebindable hotkey.
- Annotation tools beyond blur (arrows, text, shapes) — Lightshot has these,
  but they weren't requested here.
- Screenshot history/upload-to-web features.
