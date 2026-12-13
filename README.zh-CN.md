# Omacy

[English](README.md)

鼠标离开指定窗口时，Omacy 会遮住窗口内容。移回窗口即可阅读，Glassy 外观随之恢复。旁边的编辑器照常显示，Agent 也继续运行。

![在 omarchy-intel 上演示 Omacy。悬停时揭开 Agent，旁边的编辑器始终可读。](docs/media/omacy-hover-demo.gif)

[MP4 演示](docs/media/omacy-hover-demo.mp4) · [静态预览](preview.png)

## 安装

需要 **Omarchy 4.6**、**Hyprland 0.57.2** 及与当前合成器构建匹配的头文件、Python 3、CMake、pkg-config、支持 C++26 的编译器，以及 Wayland、json-c 和 GLES 开发文件。

在当前 Hyprland 会话中运行以下两条命令。如果已通过插件市场安装 Omacy，只需运行第二条。也可以在设置面板中点击「复制安装命令」，粘贴到终端执行。

```sh
omarchy plugin add https://github.com/Infinifar/Omacy.git --enable
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

安装脚本会核对 Hyprland ABI，在本机编译并加载 `~/.local/lib/omacy/omacy.so`。无需 sudo，脚本不联网、不修改桌面配置。渲染模块加载后，若顶栏仍显示警告，可点击「重新连接」。从源码目录运行 `python3 -I install.py` 也能安装模块，设置面板需单独更新。

要在登录时自动加载模块，请把下面这行加到 `~/.config/hypr/hyprland.lua`，放在 Omarchy 默认配置之后。

```lua
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/omacy/omacy.so")
```

## 使用

- 左键点击顶栏的 Omacy 图标，开启或关闭保护。
- 右键点击图标，或在 OmaPlug 里点 **OPEN**，即可编辑名单。两份名单默认各显示前两项，其余可展开。选中下拉菜单中的条目即可加入草稿，手动输入后可按回车继续添加。「保存并应用」会同时提交两个输入框里还没点「添加」的条目。如果有无效条目，整份草稿都会保留，方便修改。按 Esc 放弃草稿。
- 把鼠标移到受保护的窗口上即可揭开内容。键盘焦点可以留在编辑器里。如果 Omarchy 在打字时隐藏光标，Omacy 会恢复遮挡，移动鼠标悬停在窗口上即可再次揭开。
- 「隐私效果」可选「主题底色」（默认）、「毛玻璃」或「窗口虚化」，点击「保存并应用」生效。窗口虚化保留侧栏、对话区等大致轮廓。弹出菜单、子表面和不支持的缓冲区使用主题底色。切换效果无需重新编译。
- 「窗口虚化强度」可选「较轻」「适中」或「较强」。大号数字和图案在虚化后仍可能辨认。敏感窗口建议选择「主题底色」。
- 在「不触发遮挡的应用和浮层」里选择打开的应用或最近出现过的浮层。也可以手动输入应用 ID，或用 `layer:` 加上 `hyprctl layers` 中的浮层标识。Omarchy 版 OpenLogi 操作环的标识是 `openlogi-omarchy-actions-ring`。
- 「鼠标停在窗口内时，打字也保持显示」涵盖普通输入。独立的「输入法组字时暂停遮挡」仅在组字或选字时生效，即使光标已被隐藏。两项都以鼠标位置为准，默认关闭。

### 按应用匹配

在设置中选择已打开的窗口，也可以用下面的命令查询准确的 App ID 或 Hyprland class。

```sh
hyprctl -j clients | jq -r '.[] | [.class, .initialClass] | @tsv' | sort -u
```

也可以编辑 `${XDG_CONFIG_HOME:-$HOME/.config}/omacy/config.json`。默认内容为 `{"classes":["org.omarchy.agent"]}`。设为空名单即可清除全部保护规则。Omacy 按当前 class 精确匹配，区分大小写。在普通终端中运行 Codex 时，窗口仍使用终端的 class。要单独保护 Agent，请使用有专用 App ID 的启动器。[示例配置](examples/config.json)

## 限制

合成器在窗口原位替换内容。主题底色在支持时模糊窗后背景。毛玻璃将窗口主体压成 8×6 个色块。窗口虚化从原窗口的可见区域取样，用更密的网格模糊绘制，因此会保留更多布局和颜色。Omacy 只使用本地 Unix 套接字，运行无需网络。它用于防止旁人瞄屏，截图、录屏和屏幕共享不在保护范围内。

原生模块会核对合成器的 ABI。升级 Hyprland 后可能需要构建兼容版本。实体混合缩放显示器和硬件直接扫描输出仍待验证。[测试覆盖和渲染细节](docs/development.md)

组字开关依靠 Hyprland 的 Wayland 输入法事件。`fcitx5`、`ibus` 和 `kime` 使用 `input-method-v2` 接入时都可以走这条路径。仅在应用内部处理组字的 GTK、Qt 或 XIM 接入方式可能不会把状态交给 Hyprland。[输入法兼容说明](docs/development.md#input-methods)

## 更新与卸载

先更新插件源码，再运行同一个安装命令。旧模块在编译期间继续工作。切换模块和重新连接期间，受保护的内容会短暂显示，请在私密环境中更新。

```sh
omarchy plugin update io.github.infinifar.omacy &&
  python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

若加载失败，脚本会尝试恢复原模块。成功升级后，可用以下命令回退到上一个原生模块，界面和个人设置不变。若 Omarchy 仍在使用旧 QML，可运行 `omarchy restart shell`。

```sh
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py --rollback
```

卸载 Omacy 前，请从 Hyprland 配置中删掉可选的 `hl.plugin.load(...)` 行，然后运行以下命令。

```sh
omarchy plugin disable io.github.infinifar.omacy
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin remove io.github.infinifar.omacy
rm -i -- "$HOME/.local/lib/omacy/omacy.so" "$HOME/.local/lib/omacy/omacy.previous.so"
```

规则文件和上次保存的开关状态分别位于 XDG 配置目录和状态目录下的 `omacy` 子目录。

[开发与翻译](docs/development.md) · [MIT 许可证](LICENSE) · 顶栏交互参考了 [Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight)。
