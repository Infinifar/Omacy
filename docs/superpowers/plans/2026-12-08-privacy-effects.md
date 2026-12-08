# Privacy effects implementation plan

**Goal** Add a bilingual privacy-effect picker with theme background as the default and optional strong frosted glass derived from coarse window colors.

**Architecture** The existing version-one config command carries an optional effect. The renderer replaces eligible main-surface commands with a native render-pass element that draws window color averages over the theme background. Other paths use the existing replacement.

**Spec** The privacy effect design in `docs/development.md`.

1. Add a failing isolated display check in `tests/isolated_display.py` for an effect-only change, source color changes, glyph-edge suppression and hover. Exercise it with the current module.
2. Validate the optional effect in `native/control.cpp` and connect it to `native/privacy.cpp`. Add the small GPU implementation for coarse averaging. Run the focused display case before the wider suite.
3. Add the effect to the revision-checked config path in `Control.js`, `Service.qml` and `helpers/read_file.py`. Test absent, invalid and explicit values. Connect the panel draft and i18n catalogs to the existing save flow.
4. Run manifest validation, QML lint, CTest on `omarchy-intel` and isolated compositor tests. Document renderer fallback and CLI settings in both READMEs.

## Window blur

Add a third choice that preserves more of the original window layout. Keep the original theme background and frosted effects. The third choice uses Gaussian-weighted sampling of the visible client buffer in a bounded grid and never submits the original buffer to the output compositor. It falls back to the theme background where the normal buffer mapping cannot be established. Use the compositor's crop coordinates when a Wayland window selects a source rectangle from its buffer.

1. Extend the isolated display test to compare the third effect with frosted glass and the original image. Check that large colors and positions survive while glyph edges disappear.
2. Add the `window-blur` mode to rendering and the version-one protocol. Negotiate support before sending the mode so older modules keep protecting their windows.
3. Add **Window blur** to the existing Omarchy picker and save flow. Check both translation catalogs and older configs. Validate on `omarchy-intel` and capture an isolated comparison with synthetic content.

## Blur strength and overlay exceptions

Offer light, medium and the current strength as bounded choices for Window blur. Preserve the existing result for configurations without a preference. Use three tested Gaussian footprints, including on wide windows where the grid sets a minimum normalized radius.

An opt-in list of exact Wayland layer namespaces can retain an existing hover reveal. A listed overlay cannot reveal an already covered window, keep it visible after the pointer leaves, or change pointer input or stacking. The OpenLogi preset targets `openlogi-action-ring`.

Cover the request validation, effect-only redraw and idle/active overlay behavior before wiring the existing revision-checked save flow and bilingual panel. Keep the existing desktop installation untouched during development.

Add a separate, default-off composition setting. While Hyprland reports active preedit from the current Wayland input method, use the pointer’s known coordinates even when its icon is hidden. The pointer must still reach the protected window being composed in. Test genuine Wayland preedit through commit and pointer departure in the isolated desktop independently of ordinary typing.
