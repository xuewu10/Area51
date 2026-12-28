# Lynx Vario

iOS Build 19 source and the independently approved 600×600 Lens V4 HUD prototype.

- iOS: `Sources/`, `PreviewSources/`, `project.yml` (XcodeGen). Build 19 remains separate from the V4 prototype; integration and native Meta Mock Device Kit verification are pending.
- Lens V4: open `lens-v4/index.html` locally; see `lens-v4/README-交接说明.md` for layout, interaction, sensor and mapping requirements.
- CI: the original workflow is preserved as `docs/build.yml.example`, inactive by default to avoid unrequested build usage.
- The prototype uses demonstration data. Do not rely on it for flight navigation until the native application and physical device have been independently validated.

Map sample data © OpenStreetMap contributors, ODbL 1.0. See `lens-v4/data/ATTRIBUTION.txt`.
