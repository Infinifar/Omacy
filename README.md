# Omacy

Omacy hides selected windows when the pointer leaves them. Hover to read them with their original Glassy appearance. The editor beside them keeps drawing normally, and the Agent keeps running.

鼠标离开受保护的窗口时，Omacy 会遮住内容。移回时恢复原来的 Glassy 外观。插件用于防旁人瞄屏。截图、录屏和屏幕共享不在保护范围内。

![Omacy on omarchy-intel. The Agent is revealed on hover while the editor stays visible.](docs/media/omacy-hover-demo.gif)

[MP4 demo](docs/media/omacy-hover-demo.mp4) · [Still preview](preview.png)

## Install · 安装

Requires **Omarchy 4.6**, **Hyprland 0.57.2** with headers for the same compositor build, Python 3, CMake, pkg-config, a C++26 compiler, and Wayland and json-c development files.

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

## Use · 使用

- Left-click the Omacy bar icon to turn protection on or off.
- Right-click the icon or use **OPEN** in OmaPlug to edit **Protected apps**. The list previews the first two apps and expands on request. **Save and apply** applies your changes. Escape discards the draft.
- Move the pointer over a protected window to reveal it. Keyboard focus can stay in the editor.

右键顶栏图标，或在 OmaPlug 里点 **OPEN**，即可编辑名单。默认显示前两项，其余可展开。点击「保存并应用」提交，按 Esc 放弃草稿。

### Match an app

Choose an open window in settings, or check its exact App ID or Hyprland class.

```sh
hyprctl -j clients | jq -r '.[] | [.class, .initialClass] | @tsv' | sort -u
```

You can also edit `${XDG_CONFIG_HOME:-$HOME/.config}/omacy/config.json`. The default is `{"classes":["org.omarchy.agent"]}`. Use an empty list to protect nothing. Omacy matches the current class exactly, including case. A normal terminal running Codex still uses the terminal’s class. Use a dedicated launcher with its own App ID to protect only that Agent. [Example config](examples/config.json)

## Limits · 限制

The compositor replaces the selected window’s content with a theme-colored matte and uses backdrop blur where available. The original text is absent from the matte, and revealing a window restores its normal drawing. Omacy uses a local Unix socket and runs without network access. It is designed for shoulder-surfing privacy. Screen captures and sharing are outside its protection scope.

The native module checks the exact compositor ABI. Hyprland upgrades can require a compatible Omacy build. Physical mixed-DPI displays and hardware direct scanout remain to be verified. [Test coverage and rendering details](docs/development.md)

## Update or remove · 更新与卸载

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
