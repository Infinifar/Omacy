# Omacy

[简体中文](README.zh-CN.md) · [Install](#install) · [Upgrade](#upgrade) · [Releases](https://github.com/Infinifar/Omacy/releases)

Omacy is a window privacy plugin for Omarchy. Keep Codex running beside your editor without leaving prompts and output in plain sight. Move the pointer away to cover a selected window. Hover to read it again with its original Glassy appearance. Keyboard focus can stay in the editor.

![The pointer moves between an Agent and an editor. Only the Agent is covered when the pointer leaves.](docs/media/omacy-hover-demo.gif)

[Watch the MP4](docs/media/omacy-hover-demo.mp4) · [Still preview](preview.png)

Omacy helps keep passersby from reading your screen. It doesn’t block screenshots, recording or screen sharing.

## Install

**Omarchy 4.6 · Hyprland 0.57.2 only.** The bar plugin manages settings. A native Hyprland module draws the cover. **Both are required.**

**1. Install and enable Omacy.** Already enabled it through the marketplace? Start at step 2. For an older version, follow the [upgrade instructions](#upgrade).

```sh
omarchy plugin add https://github.com/Infinifar/Omacy.git --enable
```

**2. Build and load the renderer.** Run this in a terminal on your Hyprland desktop. Right-click the bar icon to find **Copy install command** when the renderer is unavailable.

```sh
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

The installer checks the running compositor’s ABI, builds locally and loads `~/.local/lib/omacy/omacy.so`. It needs no sudo or network access and leaves your desktop configuration alone.

<details>
<summary>Build requirements and source checkouts</summary>

Use headers matching the running Hyprland build, Python 3, CMake 3.25 or newer, pkg-config, a C++26 compiler, and development files for Wayland, json-c 0.15 or newer and GLES. From a source checkout, `python3 -I install.py` installs only the renderer.

</details>

**3. Load at login (optional).** To load the renderer automatically next time, add this line once to `~/.config/hypr/hyprland.lua` after the Omarchy defaults.

```lua
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/omacy/omacy.so")
```

## Protect an app

1. Open the app. Right-click Omacy in the bar or choose **OPEN** in OmaPlug.
2. Under **Protected apps**, pick the app or enter its exact App ID. Select **Save and apply**.
3. Hover over the bar icon to check the status. Left-click to toggle protection. Move the pointer to another window to check the cover, then back to reveal the app.

**Using Codex in a terminal?** Omacy matches the window’s current class, including case. Adding your terminal covers every window with that class. To protect just Codex, give its launcher a dedicated App ID. The default `org.omarchy.agent` is an example. Check your actual ID with `hyprctl clients`.

<details>
<summary>Find an App ID or edit the configuration file</summary>

List current classes without window titles.

```sh
hyprctl -j clients | jq -r '.[].class | select(length > 0)' | sort -u
```

Edit `${XDG_CONFIG_HOME:-$HOME/.config}/omacy/config.json` using the [example](examples/config.json). Set `"classes": []` to clear the list. Deleting the file restores the example rule.

**Save and apply** includes both text fields, even if you haven’t pressed **Add**. If the file changes while you’re editing, **Reload** discards the draft and reads the file again.

</details>

## Choose a privacy effect

| Effect | What stays visible |
| --- | --- |
| **Theme background** (default) | The theme color and, where supported, a blurred backdrop. Best for sensitive text. |
| **Frosted glass** | Broad patches of color sampled from the window. |
| **Window blur** | More of the original layout, such as a sidebar and chat area. Choose **Light**, **Medium** or **Strong** (default). |

Large letters, digits or symbols may still be recognizable with either blur effect. Popups, child surfaces and unsupported buffers use the theme background.

## Keep a window visible while working

When Hyprland hides the pointer as you type, Omacy normally covers the window. Both options below are off by default and only work while the pointer stays inside the window.

- **Keep the hovered window visible while typing** keeps text readable during direct input, after you select a character and through pauses.
- **Pause masking during input method composition** applies only while composing text or choosing a candidate. Leave the first option off for this behavior. [Fcitx 5, IBus and Kime compatibility](docs/development.md#input-methods)

To use an action ring without covering the window underneath, add it to **Apps and overlays that keep windows visible**. For the Omarchy OpenLogi ring, enter `layer:openlogi-omarchy-actions-ring`. Find other namespaces with `hyprctl layers`. An exception keeps an already visible window readable while the pointer stays over it. It won’t uncover a hidden window.

## Upgrade

Update in private. Protected content can appear briefly while the plugin reloads or the renderer reconnects.

```sh
omarchy plugin update io.github.infinifar.omacy &&
  python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

If loading fails, the installer tries to restore the previous module. After an upgrade, you can roll back the renderer without changing the panel or your settings.

```sh
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py --rollback
```

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Renderer unavailable | Run `hyprctl plugin list`. If Omacy is missing, repeat step 2. If it’s listed, choose **Reconnect** in settings. |
| The panel still looks out of date | Unlock the desktop and run `omarchy restart shell`. This restarts the whole Omarchy shell. |
| ABI mismatch after a system update | Compare `hyprctl version` with `pkg-config --modversion hyprland`. The running build and headers must match. Other Hyprland versions need a compatible Omacy release. |

<details>
<summary>Uninstall</summary>

Remove the optional Omacy login line from `hyprland.lua`, then run the following commands. Skip the unload command if the renderer is no longer loaded.

```sh
omarchy plugin disable io.github.infinifar.omacy
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin remove io.github.infinifar.omacy
rm -i -- "$HOME/.local/lib/omacy/omacy.so" "$HOME/.local/lib/omacy/omacy.previous.so"
```

These commands leave your rules and saved switch state in the `omacy` subdirectories of your XDG config and state directories.

</details>

Omacy communicates over a local Unix socket and runs offline. Physical mixed-DPI monitors and hardware direct scanout still need testing.

[Development, tests and translations](docs/development.md) · [MIT license](LICENSE) · Bar interaction inspired by [Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight).
