# Omacy

[简体中文](README.zh-CN.md)

Omacy hides selected windows when the pointer leaves them. Hover to read them with their original Glassy appearance. The editor beside them keeps drawing normally, and the Agent keeps running.

![Omacy on omarchy-intel. The Agent is revealed on hover while the editor stays visible.](docs/media/omacy-hover-demo.gif)

[MP4 demo](docs/media/omacy-hover-demo.mp4) · [Still preview](preview.png)

## Install

Requires **Omarchy 4.6**, **Hyprland 0.57.2** with headers for the same compositor build, Python 3, CMake, pkg-config, a C++26 compiler, and Wayland, json-c and GLES development files.

Run these commands from your Hyprland session. If you installed Omacy through the marketplace, run just the second command. You can also use **Copy install command** in settings when the renderer is unavailable.

```sh
omarchy plugin add https://github.com/Infinifar/Omacy.git --enable
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

The installer checks the Hyprland ABI, builds locally and loads `~/.local/lib/omacy/omacy.so`. It runs as your user, works offline and leaves desktop configuration alone. If the bar still shows a warning, choose **Reconnect**. Running `python3 -I install.py` from a source checkout installs the renderer only. Update the settings panel separately.

To load the module at login, add this line to your `~/.config/hypr/hyprland.lua` after the Omarchy defaults.

```lua
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/omacy/omacy.so")
```

## Use

- Left-click the Omacy bar icon to turn protection on or off.
- Right-click the icon or use **OPEN** in OmaPlug to edit the lists. Each shows the first two entries and expands on request. Pick an entry from the dropdown or type an ID and press Enter to add another. **Save and apply** includes both input fields. If an entry is invalid, the entire draft stays open for correction. Escape discards the draft.
- Move the pointer over a protected window to reveal it. Keyboard focus can stay in the editor. If Omarchy hides the cursor while typing, Omacy covers the window again until you move the mouse back over it.
- Under **Privacy effect**, choose **Theme background** (default), **Frosted glass**, or **Window blur**, then choose **Save and apply**. Window blur leaves the broad shape of the app visible. Menus, child surfaces and unsupported buffers use the theme background. Switching effects requires no rebuild.
- When **Window blur** is selected, set its strength to **Light**, **Medium**, or the default **Strong**. Large digits and symbols can remain recognizable. Choose **Theme background** for sensitive windows.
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

Update the plugin sources, then run the same installer. The previous module stays active during the build. Update in private because protected content can appear briefly during the switch and reconnection.

```sh
omarchy plugin update io.github.infinifar.omacy &&
  python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

If loading fails, the installer attempts to restore the previous module. After a successful upgrade, the command below rolls back the native module only. If Omarchy still shows cached QML, run `omarchy restart shell`.

```sh
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py --rollback
```

To remove Omacy, delete the optional `hl.plugin.load(...)` line from your Hyprland config, then run:

```sh
omarchy plugin disable io.github.infinifar.omacy
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin remove io.github.infinifar.omacy
rm -i -- "$HOME/.local/lib/omacy/omacy.so" "$HOME/.local/lib/omacy/omacy.previous.so"
```

The rule file and saved preference live in the `omacy` subdirectories of your XDG config and state directories.

[Development and translations](docs/development.md) · [MIT license](LICENSE) · [Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight) inspired the bar interaction.
