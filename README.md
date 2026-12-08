# Omacy

[简体中文](README.zh-CN.md)

Omacy hides selected windows when the pointer leaves them. Hover to read them with their original Glassy appearance. The editor beside them keeps drawing normally, and the Agent keeps running.

![Omacy on omarchy-intel. The Agent is revealed on hover while the editor stays visible.](docs/media/omacy-hover-demo.gif)

[MP4 demo](docs/media/omacy-hover-demo.mp4) · [Still preview](preview.png)

## Install

Requires **Omarchy 4.6**, **Hyprland 0.57.2** with headers for the same compositor build, Python 3, CMake, pkg-config, a C++26 compiler, and Wayland, json-c and GLES development files.

The Omarchy plugin installs the settings and switch. Build and load the compositor module separately to enable window protection.

```sh
omarchy plugin add https://github.com/Infinifar/Omacy.git --enable

omacy_src="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/io.github.infinifar.omacy"
omacy_build="${XDG_CACHE_HOME:-$HOME/.cache}/omacy/build"
omacy_module="$HOME/.local/lib/omacy/omacy.so"
cmake -S "$omacy_src" -B "$omacy_build" -DCMAKE_BUILD_TYPE=Release
cmake --build "$omacy_build" --parallel 2
install -Dm755 "$omacy_build/omacy.so" "$omacy_module"
hyprctl plugin load "$omacy_module"
```

To load the module at login, add this line to your `~/.config/hypr/hyprland.lua` after the Omarchy defaults.

```lua
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/omacy/omacy.so")
```

## Use

- Left-click the Omacy bar icon to turn protection on or off.
- Right-click the icon or use **OPEN** in OmaPlug to edit **Protected apps**. The list previews the first two apps and expands on request. **Save and apply** applies your changes. Escape discards the draft.
- Move the pointer over a protected window to reveal it. Keyboard focus can stay in the editor. If Omarchy hides the cursor while typing, Omacy covers the window again until you move the mouse back over it.
- Under **Privacy effect**, choose **Theme background** (default), **Frosted glass**, or **Window blur**, then choose **Save and apply**. Window blur leaves the broad shape of the app visible. Menus, child surfaces and unsupported buffers use the theme background. Rebuild and reload the renderer after updating to use the new effect.
- When **Window blur** is selected, set its strength to **Light**, **Medium**, or the default **Strong**. The new Strong matches the previous Light.
- Under **Apps and overlays that keep windows visible**, choose an open app or a recently mapped overlay. You can also type an app ID or enter a namespace from `hyprctl layers` with a `layer:` prefix. The Omarchy OpenLogi Actions Ring uses `openlogi-omarchy-actions-ring`.
- **Keep the hovered window visible while typing** applies to ordinary typing. **Pause masking during input method composition** applies while composing or choosing characters, even with a hidden cursor. Both default to off and require the pointer to stay inside the protected window.

### Match an app

Choose an open window in settings, or check its exact App ID or Hyprland class.

```sh
hyprctl -j clients | jq -r '.[] | [.class, .initialClass] | @tsv' | sort -u
```

You can also edit `${XDG_CONFIG_HOME:-$HOME/.config}/omacy/config.json`. The default is `{"classes":["org.omarchy.agent"]}`. Use an empty list to protect nothing. Omacy matches the current class exactly, including case. A normal terminal running Codex still uses the terminal’s class. Use a dedicated launcher with its own App ID to protect only that Agent. [Example config](examples/config.json)

## Limits

The compositor replaces the selected window’s content in its original draw position. Theme background uses backdrop blur where available. Frosted glass samples the main surface into an 8×6 color grid. Window blur samples the visible source rectangle and uses a denser, smoothed grid so more of the layout and colors remain visible. Omacy uses a local Unix socket and runs without network access. It is designed for shoulder-surfing privacy. Screen captures and sharing are outside its protection scope.

The native module checks the exact compositor ABI. Hyprland upgrades can require a compatible Omacy build. Physical mixed-DPI displays and hardware direct scanout remain to be verified. [Test coverage and rendering details](docs/development.md)

Composition detection uses the active Wayland `input-method-v2` connection from packages such as `fcitx5`, `ibus` and `kime`. Toolkit-only and XIM connections may keep the composition state inside the application. [Input method compatibility](docs/development.md#input-methods)

## Update or remove

Update the shell side with `omarchy plugin update io.github.infinifar.omacy`. If Omarchy still shows cached QML, run `omarchy restart shell`. When the native module changes, unload the old one before rebuilding, replacing and loading it.

To remove Omacy, delete the optional `hl.plugin.load(...)` line from your Hyprland config, then run:

```sh
omarchy plugin disable io.github.infinifar.omacy
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin remove io.github.infinifar.omacy
rm -i -- "$HOME/.local/lib/omacy/omacy.so"
```

The rule file and saved preference live in the `omacy` subdirectories of your XDG config and state directories.

[Development and translations](docs/development.md) · [MIT license](LICENSE) · [Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight) inspired the bar interaction.
