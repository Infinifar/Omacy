# Omacy

[English](README.md)

鼠标离开指定窗口时，Omacy 会遮住窗口内容。移回窗口即可阅读，Glassy 外观随之恢复。旁边的编辑器照常显示，Agent 也继续运行。

![在 omarchy-intel 上演示 Omacy。悬停时揭开 Agent，旁边的编辑器始终可读。](docs/media/omacy-hover-demo.gif)

[MP4 演示](docs/media/omacy-hover-demo.mp4) · [静态预览](preview.png)

## 安装

需要 **Omarchy 4.6**、**Hyprland 0.57.2** 及与当前合成器构建匹配的头文件、Python 3、CMake、pkg-config、支持 C++26 的编译器，以及 Wayland 和 json-c 开发文件。

Omarchy 插件提供设置和开关。要启用窗口保护，还需单独构建并加载合成器模块。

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

要在登录时自动加载模块，请把下面这行加到 `~/.config/hypr/hyprland.lua`，放在 Omarchy 默认配置之后。

```lua
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/omacy/omacy.so")
```

## 使用

- 左键点击顶栏的 Omacy 图标，开启或关闭保护。
- 右键点击图标，或在 OmaPlug 里点 **OPEN**，即可编辑「受保护的应用」。名单默认显示前两项，其余可展开。点击「保存并应用」提交，按 Esc 放弃草稿。
- 把鼠标移到受保护的窗口上即可揭开内容。键盘焦点可以留在编辑器里。

### 按应用匹配

在设置中选择已打开的窗口，也可以用下面的命令查询准确的 App ID 或 Hyprland class。

```sh
hyprctl -j clients | jq -r '.[] | [.class, .initialClass] | @tsv' | sort -u
```

也可以编辑 `${XDG_CONFIG_HOME:-$HOME/.config}/omacy/config.json`。默认内容为 `{"classes":["org.omarchy.agent"]}`。设为空名单即可清除全部保护规则。Omacy 按当前 class 精确匹配，区分大小写。在普通终端中运行 Codex 时，窗口仍使用终端的 class。要单独保护 Agent，请使用有专用 App ID 的启动器。[示例配置](examples/config.json)

## 限制

合成器用与主题协调的遮罩替换窗口内容，并在支持时模糊窗后背景。遮罩中没有原文字，揭开后恢复正常绘制。Omacy 只使用本地 Unix 套接字，运行无需网络。它用于防止旁人瞄屏，截图、录屏和屏幕共享不在保护范围内。

原生模块会核对合成器的 ABI。升级 Hyprland 后可能需要构建兼容版本。实体混合缩放显示器和硬件直接扫描输出仍待验证。[测试覆盖和渲染细节](docs/development.md)

## 更新与卸载

运行 `omarchy plugin update io.github.infinifar.omacy` 更新界面组件。如果 Omarchy 仍在使用缓存的 QML，可运行 `omarchy restart shell`。原生模块有更新时，先卸载旧模块，再重新构建、替换并加载。

卸载 Omacy 前，请从 Hyprland 配置中删掉可选的 `hl.plugin.load(...)` 行，然后运行以下命令。

```sh
omarchy plugin disable io.github.infinifar.omacy
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin remove io.github.infinifar.omacy
rm -i -- "$HOME/.local/lib/omacy/omacy.so"
```

规则文件和上次保存的开关状态分别位于 XDG 配置目录和状态目录下的 `omacy` 子目录。

[开发与翻译](docs/development.md) · [MIT 许可证](LICENSE) · 顶栏交互参考了 [Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight)。
