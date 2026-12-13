# Omacy development

## Rendering and the Hyprland API

Omacy replaces a concealed window’s surface draw commands in their original stacking order. Blur samples the backdrop where Hyprland supports it. The theme background discards the client’s original draw. Both glass effects retain coarse colors from the main surface, so unusually large text or symbols may remain recognizable. The shell uses a local Unix socket to send exact class names, the switch state and the theme tint. It does not poll the compositor or read window titles or contents.

The renderer currently targets Hyprland 0.57.2. [`native/privacy.cpp`](../native/privacy.cpp) groups the private members accessed by the module. These include render-pass entries, popup fade ownership, drag state, focus-rule bookkeeping and whether Hyprland hid the cursor on a key press. The public window transformer works on the main pass. Popups and closing snapshots go through separate paths. Keep the module’s ABI check when switching to public C++ interfaces. Upstream commit `361cb00` still keeps render-pass entries private and limits the transformer to the main pass. [Render-pass header](https://github.com/hyprwm/Hyprland/blob/361cb009d331c0a17f9138e0c52c0ad2c7c92592/src/render/pass/Pass.hpp) · [Window transformer](https://github.com/hyprwm/Hyprland/blob/361cb009d331c0a17f9138e0c52c0ad2c7c92592/src/render/transformer/Transformer.hpp)

### Migrate when public interfaces are available

1. Use a documented compositor hook to omit or replace a selected surface draw in place. Verify that it preserves stacking order, clipping and transforms and exposes the owner of popups and fade snapshots.
2. Migrate drag handling and temporary focus-rule updates separately when Hyprland exposes the metadata or operations those paths need. Remove each private accessor after the corresponding tests pass.
3. Compare pixels and input behavior with the current renderer. Cover Glassy hover, translucent occluders, subsurfaces, popups, closing fades, drag previews, pointer versus keyboard focus, multiple outputs, and disabling or unloading the module. Recheck fullscreen direct scanout on suitable hardware.

Until these interfaces cover the relevant paths, keep the 0.57.2 implementation and its tests as the reference. Changing the rendering API does not require changing the QML settings or the local socket protocol.

The upstream request should focus on replacing or omitting a window-owned surface draw while retaining compositor ownership of damage and frame callbacks. Hyprland has a dedicated category for renderer feature requests. Search it for an equivalent proposal before posting. [Hyprland renderer discussions](https://github.com/hyprwm/Hyprland/discussions/categories/feature-requests-renderer)

## Configuration

The shell reads the `omacy/config.json` rule list from the XDG config directory and the last switch preference from `omacy/state.json` in the XDG state directory. Class names are literal, including case, spaces, and Unicode. The rule file is limited to 256 KiB and 128 classes of up to 256 UTF-8 bytes each. The combined control message is limited to 64 KiB. An invalid edit keeps the last valid list. Deleting the config restores the built-in example rule.

The renderer uses a temporary `no_follow_mouse` rule when protection is active and restores the prior rule evaluation when it is disabled. Explicit higher-priority overrides still apply. A fade already underway when the module loads may have lost its owner. Independent top-level windows use their own classes. A click-through overlay without useful regions can temporarily keep targets on that output concealed.

The optional `revealDuringIme` boolean in `omacy/config.json` defaults to false. The existing config and socket key keep their names so saved settings continue to work. When enabled, a cursor hidden by Hyprland during typing still counts for hover at its last position. The window stays visible while the pointer is inside, including after a character is committed or after a pause. Moving outside restores concealment. The renderer does not inspect keystrokes or input method events to track this preference.

`ignoredLayers` and `ignoredApps` are optional lists of up to 32 exact Wayland layer namespaces and app IDs respectively. Exceptions retain an existing hover reveal while the pointer still reaches the same protected window underneath. An app on the protection list still receives protection if it also appears in the exception list. For compatibility, `openlogi-action-ring` and its old shorthand `openlogi` also match `openlogi-omarchy-actions-ring`. The panel lists layers seen through `openlayer` events during the current shell session. [OpenLogi Actions Ring](https://openlogi.org/docs/features/actions-ring)

### Input methods

`revealDuringComposition` defaults to false and works independently of the typing preference. A non-empty preedit from Hyprland’s accepted `input-method-v2` client allows the hidden pointer to count for hover only on the focused composition window. Commit, cancel, disabling or resetting the text input and losing focus end the exception. Omacy retains the window identity and never copies or logs the text.

- Fcitx 5 package `fcitx5` covers engines including `fcitx5-chinese-addons`, `fcitx5-rime`, `fcitx5-mozc` and `fcitx5-hangul` when using the native Wayland frontend. [Fcitx 5 Wayland setup](https://fcitx-im.org/wiki/Using_Fcitx_5_on_Wayland)
- IBus package `ibus` covers engines such as `ibus-libpinyin`, `ibus-rime`, `ibus-mozc` and `ibus-hangul` when the Wayland panel attaches through `input-method-v2`. [IBus Hyprland setup](https://github.com/ibus/ibus/wiki/WaylandDesktop#hyprland-desktop-environment)
- Kime package `kime` uses its Wayland frontend. GTK, Qt or XIM connections that handle preedit entirely inside the application are outside this protocol path. [Kime package and frontend documentation](https://github.com/Riey/kime)

### Privacy effect design

The settings panel offers **Theme background** as the default, **Frosted glass**, and **Window blur**. The effect is saved and applied with the app list. `privacyEffect` accepts `theme`, `frosted`, or `window-blur`. Existing configurations without the field retain the theme background. A new shell with an older native module requests the theme background until the renderer confirms it supports window blur.

The theme background uses Hyprland's backdrop blur where available. Frosted glass interpolates coarse color averages over the theme background. Window blur uses a 24×18 grid with nominal Gaussian sampling footprints of 34, 62, and 72 logical pixels. The Light preset still uses the saved `blurStrength` value 52. The default is 72, and saved 90 or 110 values are normalized to 72. Both modes respect the source rectangle selected by the Wayland client, including Chromium's cropped main buffers. The replacement pass uses the theme background for unsupported buffers, failures, popups, child surfaces, animated snapshots and captures.

Validate the frosted effect with fixed synthetic content and a controlled backdrop. A broad change to the client's colors must alter the frosted output. High-contrast text must lose its glyph edges. Switching effects must repaint an idle protected window, and moving the pointer over it must restore the original window. Unsupported surfaces must still pass the existing concealment tests.

### Reusing sampled colors

Each main surface and output can reuse its own 8×6 or 24×18 texture. The cache holds at most 64 grids in order of recent use. It retains weak references to the surface, window, output monitor and source texture. Only the sampled color grid has a persistent texture allocation. The client buffer is marked in use only when the shader reads it. The live theme backdrop, opacity, rounding and clip are still drawn on every affected frame.

A buffer, damage, viewport, scale or transform commit invalidates the result even when the client reuses its texture. A change to the crop, effective size or source texture also forces a new sample. Damage for a concealed source change covers the window before Hyprland records its buffer history. While the pointer reveals a window, ordinary damage applies. Moving away can reuse an unchanged grid. A redraw of an unrelated overlay no longer expands to the entire protected window on a cache hit. Closing a window, changing its class, changing rules or disabling the renderer clears the relevant entries.

For a performance check, count calls to `glDrawArrays` in `blurredColors` in a disposable build. Warm up two 540×260 windows on a 1280×720 output, then alternate the fixture patterns 12 times on a 100×64 floating window over the first target. Repeat with changes to the target itself. This comparison used a nested Hyprland 0.57.2 session. Absolute counts vary with frame scheduling. These counts measure grid generation only and give no estimate of GPU time.

| Source of updates | Effect | v0.2.3 | With cache |
| --- | --- | ---: | ---: |
| Floating window | Window blur, Light | 13 | 0 |
| Floating window | Frosted glass | 14 | 0 |
| Protected window | Window blur, Light | 12 | 12 |

## Validation

Run the manifest validator before linting the QML files. Quickshell supplies the `qs` import namespace at runtime. For Qt’s standalone linter, map it in a temporary directory outside the checkout. Use an out-of-tree build for development. The installer builds in a disposable staging directory with tests disabled. [Design notes](superpowers/specs/2026-12-08-omacy-design.md)

```sh
omarchy plugin validate .
omacy_imports=$(mktemp -d)
ln -s "${OMARCHY_PATH:-/usr/share/omarchy}/shell" "$omacy_imports/qs"
/usr/lib/qt6/bin/qmllint -W 0 -I "$omacy_imports" BarWidget.qml Panel.qml Service.qml Control.js
unlink "$omacy_imports/qs"
rmdir "$omacy_imports"
omacy_build=$(mktemp -d)
cmake -S . -B "$omacy_build" -DCMAKE_BUILD_TYPE=Release
cmake --build "$omacy_build" --parallel 2
ctest --test-dir "$omacy_build" --output-on-failure
```

The panel test uses Qt Test offscreen with the installed Omarchy controls and a temporary shell host. It exercises settings reload, pending edits, dropdown selection and short screens without launching Quickshell. The installer tests substitute disposable commands and a temporary home for failure cases.

The settings service updates all fields before publishing a new configuration revision. A clean panel can reload synchronously. Unsaved changes, including entries in either text field, require explicit reload on conflict. Both fields are validated together before the save helper writes anything. New app entries are mutually exclusive across the two lists. Existing overlapping configuration files still give protection priority.

### Translations · 翻译贡献

Omacy follows **Setup → Region → Language** and ships English and Simplified Chinese. To add a language, copy [`i18n/en.json`](../i18n/en.json) to `i18n/<language-tag>.json` using the Omarchy language tag, such as `de` or `pt-BR`. Keep the JSON keys and placeholders such as `%1`, and use the new language’s CLDR plural categories with an `other` form. Partial translations fall back to the base language and English. A pull request can contain only the new JSON file. Include the language tag and the screens you checked in the PR.

### Display acceptance · 桌面验收

The display suite starts a private labwc headless compositor and launches Hyprland inside it. Fixtures contain synthetic text. It captures the outer compositor’s presented frames for the primary output and the nested compositor’s framebuffer for the second virtual output. Its namespace has a render node and private Wayland sockets. It has no access to the user's home directory, session buses or physical KMS device.

| Checked in the isolated desktop | What the test compares |
| --- | --- |
| Two selected windows and an editor, including a real dwindle tiled pair | Two different target texts produce identical concealed pixels. Hover restores the same pixels as disabling Omacy. The editor retains its contents. |
| Pointer and keyboard focus | With `follow_mouse = 1`, hovering reveals the Agent and the editor still receives a keyboard event. Click and scroll reach the application and disabling protection restores stock focus behavior. |
| Cursor hidden during typing | With Omarchy’s `hide_on_key_press`, the first key press covers the hovered window with the setting off. With the setting on, the window stays visible until the pointer leaves, and further typing with the pointer outside does not reveal it. |
| Privacy effects | Switching effects repaints an idle target. Window blur and frosted glass produce different output from the same source. Broad source colors survive and sharp glyph edges disappear. Hover restores the original pixels. |
| Floating occlusion, XDG menus and Wayland child surfaces | A translucent foreground window keeps its place. A menu’s transparent, noninteractive edge does not reveal its parent. Changing the backdrop affects the glass tint, while changing the concealed text has no effect. |
| Notification layers | The idle notification strip does not interfere with hover. An active notification covers the target even when the pointer is stationary. A click-through OSD still passes clicks. |
| Wayland drag previews | A drag image from a concealed target disappears when it leaves that target. Drag images from ordinary windows retain their original pixels. |
| Geometry and lifecycle | Workspace changes, Omarchy minimize and dock restore, closing the client, a controller disconnect and unloading the module restore the expected pixels. |
| Mixed DPI | The target is moved between simultaneous 1× and 1.25× virtual outputs. Coverage and hover are checked in each output’s coordinates. |

For the display test, install labwc (tested with 0.20.3), Bubblewrap, grim, wtype, GTK 4 with its development files, Python with PyGObject and pycairo, a C compiler, the Wayland development tools and wlr-protocols. The notification test also uses the optional gtk4-layer-shell GObject introspection package. Run from a checkout on a machine with a DRM render node:

```sh
/usr/bin/python3 tests/isolated_display.py --module "$omacy_build/omacy.so"
```

The default suite includes `--case cache` for independent windows, hover updates, floating overlays and resizing. Run `--case install` separately to build from local sources twice and check first install, replacement, rollback and recovery after a rejected load under a private HOME. It verifies that the module masks a test window after each switch. The real installer runs only on explicit invocation. It stages files under `~/.local/lib/omacy`, serializes installs with a directory lock, checks the build ABI, and switches the module with an atomic rename. A disconnected shell releases protection until it reconnects. The last different native build is retained as `omacy.previous.so`.

Use `--help` for alternative paths to the render node, labwc and the virtual-pointer protocol. The full display suite ran in a local isolated compositor. An earlier version passed right-click positioning, keeping the panel stationary, Escape and the OmaPlug settings entry on a physical Omarchy 4.6 desktop with one 1× display. The scrollable panel was tested offscreen. Check it in the running shell, including mixed-DPI physical monitors and side or bottom bars. Hardware KMS direct scanout also needs hands-on acceptance.

### Demo recording

The [eight-second recording](media/omacy-hover-demo.mp4) shows the running Hyprland 0.57.2 module from v0.2.2 on `omarchy-intel`. The VM’s render node could not allocate buffers for a nested compositor, so the capture used a temporary 2× virtual output in its existing Hyprland session. The output contained two synthetic GTK windows. Pixel checks covered a change to the Agent’s text while it was masked, hover restoration, and the editor staying readable. The captured desktop frames were cropped and captioned. The test module and virtual output were removed after capture.
