# Omacy

Omacy keeps a tiled Agent running while hiding its text from people walking past. Move the pointer onto a protected window to read it with its normal Omarchy Glassy appearance. Move onto the editor beside it and the Agent is concealed again. A native Omarchy bar button switches protection on or off across all monitors.

**插件 ID** `io.github.infinifar.omacy`。本插件用于防旁人瞄屏。指针、名单与总开关决定可见性，键盘焦点可以独立留在编辑器里。截图、录屏和屏幕共享不在保护承诺内。

![Synthetic test desktop showing one hovered Agent, a second concealed Agent and an unaffected editor](preview.png)

## Requirements · 依赖

- Omarchy 4.6 with the Quickshell-based shell. The widget and its service use QML in the existing shell.
- Hyprland **0.57.2** and the headers for the **same compositor build**. The renderer is a C++ module loaded inside Hyprland. Its loader checks Hyprland’s build and dependency ABI. The initial target is upstream commit `11cbc6c`.
- Python 3 at `/usr/bin/python3` with its standard library. The service reads two small files at startup and rereads the rule file after an edit. File reads run outside the shell process and enforce their byte limits before returning the data.
- A C++26-capable compiler compatible with your Hyprland build, CMake, pkg-config, Wayland development files and json-c. On the reference Arch system, Hyprland and json-c include their headers. Omacy runs as your user. It uses a local Unix socket and has no runtime network dependency.

## Install · 安装

Run these commands yourself in your Omarchy session. The first command checks out the repository into the shell’s plugin directory, enables its QML service and offers a position for the widget. The widget needs the compositor module before it can protect anything.

```sh
omarchy plugin add https://github.com/Infinifar/Omacy.git --enable
```

Build from that checkout, keeping build products outside the shell’s watched directory. The final command asks Hyprland to load the locally built module for this session.

```sh
omacy_src="$HOME/.config/omarchy/plugins/io.github.infinifar.omacy"
omacy_build="${XDG_CACHE_HOME:-$HOME/.cache}/omacy/build"
omacy_module="$HOME/.local/lib/omacy/omacy.so"
cmake -S "$omacy_src" -B "$omacy_build" -DCMAKE_BUILD_TYPE=Release
cmake --build "$omacy_build" --parallel 2
ctest --test-dir "$omacy_build" --output-on-failure
install -Dm755 "$omacy_build/omacy.so" "$omacy_module"
hyprctl plugin load "$omacy_module"
```

To load it on future logins, add the following line to your personal `~/.config/hypr/hyprland.lua` after the Omarchy defaults. The switch defaults to the left side of the centered group. To add it to the bar later, run `omarchy bar put io.github.infinifar.omacy --section centerBegin`.

```lua
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/omacy/omacy.so")
```

## Choose windows · 指定应用

Right-click the Omacy bar icon to open **Protected apps** next to the pointer on that display. The panel stays in place while you edit. Choose an open app or type its exact App ID, then click **Add**. Remove entries with the × button. **Save and apply** writes the list to `omacy/config.json` and sends it to the renderer. The panel reports when the renderer confirms the active rules. **Cancel** or Escape discards the draft. The left button still toggles protection. With keyboard focus on the widget, the Menu key or Shift+F10 opens the settings next to the icon.

OmaPlug also opens the same settings panel. Find the enabled Omacy entry and click **OPEN**. This works when the Omacy widget is absent from the bar layout.

The list previews the first two apps. Use the disclosure button to show the rest and scroll through longer lists. Omacy uses the icon from the local desktop entry when it can match the App ID or class, with a generic icon for unmatched apps.

右键状态栏图标，应用名单会在点击处附近打开，并保持在原处。也可以在 OmaPlug 的 Omacy 条目中点击 **OPEN**。名单默认显示前两项，其余应用可展开并滚动查看。匹配到本机启动器时会显示应用图标。可从已打开的应用中选择，也可手动填写 App ID。点击「保存并应用」提交名单。取消或按 Esc 可放弃草稿。

List the identifiers of open windows without printing their titles or contents. For native Wayland clients, Hyprland exposes the application ID as `class`. Omacy matches the **current** value exactly, including case.

```sh
hyprctl -j clients | jq -r '.[] | [.class, .initialClass] | @tsv' | sort -u
```

The default list contains only `org.omarchy.agent`. To customize it, put this JSON in `${XDG_CONFIG_HOME:-$HOME/.config}/omacy/config.json`. A runnable example is included. [Example configuration](examples/config.json)

```json
{
  "classes": ["org.omarchy.agent"]
}
```

Add each application you want to cover to the array. Use `[]` for an empty list. Omacy watches edits and keeps the last valid configuration if an edit is malformed. The first time protection is enabled, the default preference is on. Later starts restore your last manual choice from `${XDG_STATE_HOME:-$HOME/.local/state}/omacy/state.json`.

The config file can be up to 256 KiB and hold 128 distinct class names of up to 256 UTF-8 bytes each. Spaces, case and Unicode characters are significant. The combined control message must fit in 64 KiB. Wildcards and regular-expression syntax have no special meaning. Deleting the file restores the built-in Agent rule.

在普通终端直接运行 `codex` 时，窗口通常仍使用终端的 class。建议用上面的命令检查独立启动器，并仅填写它专用的 ID。将通用终端 class 写入名单会保护该 class 下的每个窗口。插件不读取进程命令行、提示词、窗口标题或剪贴板来推断运行的程序。

## Use · 使用

Click the bar button to toggle protection. The switch reports the compositor’s acknowledgement. An unavailable backend or a configuration error is visible in the widget. After loading the module, allow up to a minute for a disconnected service to reconnect. An enabled rule list applies to newly opened matching windows as well as existing ones. With Hyprland’s usual `follow_mouse = 1`, Omacy installs a temporary `no_follow_mouse` rule for the selected classes. Hover reveals the Agent while the editor keeps keyboard focus. Clicking can still focus the Agent. Disabling protection removes the temporary rule. Explicit higher-priority window overrides and compositor cursor warps still apply.

Try two Agent windows and a separate editor. Keep the pointer motionless on the editor and focus an Agent with a shortcut that leaves the pointer in place. The Agent should stay concealed. Put a floating editor in front of a protected Agent and then move the pointer over the editor. The editor should remain readable over the concealed Agent.

## How the effect works · 遮挡原理

Omacy uses a **replacement matte**. For a concealed window the compositor replaces the drawing commands for the application's surfaces, including its Wayland menus, with theme-colored geometry at the same position in the rendering order. Where Hyprland supplies background blur, the matte uses the blurred backdrop and a theme tint. Other surfaces get an opaque tint. Both paths remove the original glyphs. An editor in front of the matte keeps drawing normally. Revealing the window lets Hyprland draw its original surface again.

Hyprland’s window transformer can access the window’s own framebuffer, but its interface covers only the main render pass. Menus can render outside the window bounds and closing animations can use independent snapshots. The replacement works on the surfaces in the final render queue. It also avoids relying on a blur radius that could leave a large prompt or heading recognizable. This is why the small native component is necessary in addition to the QML shell plugin. The implementation is tied to the 0.57.2 render-pass layout. [Hyprland window transformer](https://github.com/hyprwm/Hyprland/blob/v0.57.2/src/render/transformer/Transformer.hpp) · [Hyprland renderer](https://github.com/hyprwm/Hyprland/blob/v0.57.2/src/render/Renderer.cpp)

The QML service maintains one user-only socket under the running compositor’s instance directory. It sends exact classes, the theme tint and the switch state. The compositor reads the pointer and the scene during normal input and rendering. No daemon polls `hyprctl`, captures the screen or stores window contents. Omacy is intended for shoulder-surfing privacy. Capture software, other compositor plugins, a compromised user session and data displayed by unrelated applications are outside its protection.

Some render-pass and focus-rule data come from Hyprland internals, so the native module is specific to the documented ABI. During a non-rectangular window animation, an ambiguous pointer hit keeps the window concealed until its shape settles. A fade already in progress when the module is first loaded may have lost its owner information. Separate X11 top-level popups and other applications' overlays are governed by their own identities.

A visible click-through overlay can omit both its input and opaque regions. Omacy then treats the overlay’s bounds as covered, which can briefly keep a target concealed anywhere on the output while Omarchy’s fullscreen volume OSD is visible.

## Update and remove · 更新与回退

The 0.2.x settings panel works with the 0.1.0 renderer. Run `omarchy plugin update io.github.infinifar.omacy` to update the shell plugin. If Omarchy 4.6 still has the previous QML files cached, run `omarchy restart shell` once to load the updated panel.

For updates that change the native module, switch protection off and unload the old module before replacing it. Then update the shell plugin and repeat the build, install and load commands above. A different Hyprland release needs a compatible Omacy revision. An ABI error means that the installed module cannot protect windows in the current session.

```sh
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin update io.github.infinifar.omacy
```

To remove Omacy completely, first delete its optional `hl.plugin.load(...)` line. Disable the shell service, unload the module if it is loaded, remove the checkout and delete the installed module.

```sh
omarchy plugin disable io.github.infinifar.omacy
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin remove io.github.infinifar.omacy
rm -i -- "$HOME/.local/lib/omacy/omacy.so"
```

Your rule file, saved preference and build cache can be removed separately. To restore normal rendering immediately while keeping Omacy installed, turn off the bar switch. Disconnecting the shell’s controller also clears the effect.

## Development

Run the manifest validator before linting the QML files. Quickshell supplies the `qs` import namespace at runtime. For Qt’s standalone linter, map it in a temporary directory outside the checkout. Native build and test commands are shown under Install. [Design notes](docs/superpowers/specs/2026-12-08-omacy-design.md)

```sh
omarchy plugin validate .
omacy_imports=$(mktemp -d)
ln -s "${OMARCHY_PATH:-/usr/share/omarchy}/shell" "$omacy_imports/qs"
/usr/lib/qt6/bin/qmllint -W 0 -I "$omacy_imports" BarWidget.qml Panel.qml Service.qml Control.js
unlink "$omacy_imports/qs"
rmdir "$omacy_imports"
```

### Translations · 翻译贡献

Omacy follows **Setup → Region → Language** and ships English and Simplified Chinese. To add a language, copy [`i18n/en.json`](i18n/en.json) to `i18n/<language-tag>.json` using the Omarchy language tag, such as `de` or `pt-BR`. Keep the JSON keys and placeholders such as `%1`, and use the new language’s CLDR plural categories with an `other` form. Partial translations fall back to the base language and English. A pull request can contain only the new JSON file. Include the language tag and the screens you checked in the PR.

### Display acceptance · 桌面验收

The display suite starts a private labwc headless compositor and launches Hyprland inside it. Fixtures contain synthetic text. It captures the outer compositor’s presented frames for the primary output and the nested compositor’s framebuffer for the second virtual output. Its namespace has a render node and private Wayland sockets. It has no access to the user's home directory, session buses or physical KMS device.

| Checked in the isolated desktop | What the test compares |
| --- | --- |
| Two selected windows and an editor, including a real dwindle tiled pair | Two different target texts produce identical concealed pixels. Hover restores the same pixels as disabling Omacy. The editor retains its contents. |
| Pointer and keyboard focus | With `follow_mouse = 1`, hovering reveals the Agent and the editor still receives a keyboard event. Click and scroll reach the application and disabling protection restores stock focus behavior. |
| Floating occlusion, XDG menus and Wayland child surfaces | A translucent foreground window keeps its place. A menu’s transparent, noninteractive edge does not reveal its parent. Changing the backdrop affects the glass tint, while changing the concealed text has no effect. |
| Notification layers | The idle notification strip does not interfere with hover. An active notification covers the target even when the pointer is stationary. A click-through OSD still passes clicks. |
| Wayland drag previews | A drag image from a concealed target disappears when it leaves that target. Drag images from ordinary windows retain their original pixels. |
| Geometry and lifecycle | Workspace changes, Omarchy minimize and dock restore, closing the client, a controller disconnect and unloading the module restore the expected pixels. |
| Mixed DPI | The target is moved between simultaneous 1× and 1.25× virtual outputs. Coverage and hover are checked in each output’s coordinates. |

For the display test, install labwc (tested with 0.20.3), Bubblewrap, grim, wtype, GTK 4 with its development files, Python with PyGObject and pycairo, a C compiler, the Wayland development tools and wlr-protocols. The notification test also uses the optional gtk4-layer-shell GObject introspection package. Run from a checkout on a machine with a DRM render node:

```sh
/usr/bin/python3 tests/isolated_display.py --module "$omacy_build/omacy.so"
```

Use `--help` for alternative paths to the render node, labwc and the virtual-pointer protocol. The display tests ran in a local isolated compositor. The `omarchy-intel` test VM passed manifest, QML and build checks, but its VMware render node could not allocate buffers for the isolated compositor. On a physical Omarchy 4.6 desktop with one 1× display, right-click positioning, keeping the panel stationary, Escape and the OmaPlug settings entry were verified in the running shell. Settings placement on mixed-DPI physical monitors or with the bar on a side or bottom edge, and hardware KMS direct scanout, still need hands-on acceptance.

Omacy is an independent MIT-licensed project. Privacy Spotlight inspired the bar interaction. [License](LICENSE) · [Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight)
