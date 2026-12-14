# Daily Check-in

A daily check-in board with six fixed study tasks that reset every morning at 5:00. Landscape by default with time and date on top; tap a task to tick it off and strike it through. It tracks total tasks, completed count, completion rate and full-attendance days, can switch between landscape and portrait, and can be set as the lock screen.

## Device and platform

Built for the XTEINK X4 Pro E Ink reader (InkApp devices such as S4 and X4 Classic where supported), written in Lua on the InkApp AI Studio platform. Current version: 2.0.2 (see `project-files/manifest.json`).

## Structure

- `project-files/` — the app source (Lua). Entry point and modules live here; `manifest.json` describes the app.
- `assets/` — icons and artwork in raw and `.xic` runtime form.
- `xtapp-studio/` — Studio project metadata from the export, kept so the project can be re-imported into InkApp AI Studio.

## Status

Maintained by Mark. Exported from InkApp AI Studio for open-source release; the feedback QR asset was removed from this public copy.

## License

MIT
