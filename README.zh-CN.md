# Omacy

[English](README.md) · [安装](#安装) · [升级](#升级) · [版本记录](https://github.com/Infinifar/Omacy/releases)

Omacy 是 Omarchy 的窗口隐私插件。把 Codex 和编辑器并排放，鼠标移到编辑器时，Omacy 就会遮住 Codex 的提示词和输出。移回 Codex 时，窗口恢复原来的 Glassy 外观。Codex 继续运行，键盘焦点可以留在编辑器里。

![鼠标在 Agent 和编辑器之间移动。移出 Agent 后，只有 Agent 窗口被遮住。](docs/media/omacy-hover-demo.gif)

[观看 MP4](docs/media/omacy-hover-demo.mp4) · [静态预览](preview.png)

Omacy 用于防止旁人瞄屏。截图、录屏和屏幕共享仍可能显示窗口内容。

## 安装

**适用于 Omarchy 4.6，目前只支持 Hyprland 0.57.2。** 顶栏插件负责设置，Hyprland 原生模块负责遮挡，**两者都需要安装**。

**1. 安装并启用顶栏插件。** 已通过插件市场启用 Omacy，请从第 2 步开始。旧版用户请直接看[升级](#升级)。

```sh
omarchy plugin add https://github.com/Infinifar/Omacy.git --enable
```

**2. 编译并加载渲染模块。** 在当前 Hyprland 桌面打开终端，运行以下命令。也可以右键点击顶栏图标，选择「复制安装命令」，再粘贴到终端执行。

```sh
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

脚本会核对当前 Hyprland 的 ABI，在本机编译并加载 `~/.local/lib/omacy/omacy.so`。这个过程无需 sudo，不联网，也不会修改桌面配置。

<details>
<summary>编译依赖和源码安装</summary>

需要与当前运行的 Hyprland 构建匹配的头文件、Python 3、CMake 3.25 或更高版本、pkg-config、支持 C++26 的编译器，以及 Wayland、json-c 0.15 或更高版本和 GLES 的开发文件。在源码目录运行 `python3 -I install.py` 只会安装渲染模块。

</details>

**3. 登录时自动加载（可选）。** 如果希望下次登录后也能直接使用，请在 `~/.config/hypr/hyprland.lua` 的 Omarchy 默认配置之后添加下面这行。只需添加一次。

```lua
hl.plugin.load(os.getenv("HOME") .. "/.local/lib/omacy/omacy.so")
```

## 保护指定应用

1. 打开要保护的应用，右键点击顶栏的 Omacy 图标，或在 OmaPlug 中点击 **OPEN**。
2. 在「受保护的应用」中选择已打开的应用，或输入准确的 App ID，点击「保存并应用」。
3. 鼠标悬停在顶栏图标上可查看保护状态，左键点击可切换总开关。开启后，把鼠标移到其他窗口，再移回来，确认内容会随之遮挡和恢复。

**只想保护 Codex？** 请用带独立 App ID 的启动器打开它。Omacy 按窗口当前的 class 精确匹配，区分大小写。直接添加普通终端会让所有同类窗口都被遮挡。默认的 `org.omarchy.agent` 只是示例，请用 `hyprctl clients` 确认实际 ID。

<details>
<summary>查询 App ID 或手动编辑配置</summary>

列出所有已打开窗口的 class，隐藏窗口标题并去重。

```sh
hyprctl -j clients | jq -r '.[].class | select(length > 0)' | sort -u
```

可参照[示例配置](examples/config.json)编辑 `${XDG_CONFIG_HOME:-$HOME/.config}/omacy/config.json`。要清空保护名单，请设置 `"classes": []`。删除配置文件会恢复示例规则。

「保存并应用」会一并提交两个输入框里还没点「添加」的内容。若编辑期间配置文件被其他程序更改，点击「重新加载」会放弃当前草稿，重新读取文件。

</details>

## 选择隐私效果

| 效果 | 遮挡后还能看到什么 |
| --- | --- |
| **主题底色**（默认） | 显示主题背景色，支持时会模糊窗口后方的背景。建议用于敏感文字。 |
| **毛玻璃** | 从原窗口取样，只保留大致色块。 |
| **窗口虚化** | 保留侧栏、对话区等布局轮廓。可选「较轻」「适中」「较强」，默认「较强」。 |

毛玻璃和窗口虚化都可能让大号文字、数字或图案依稀可辨。弹出菜单、子表面和不支持的缓冲区会使用主题底色。

## 打字或调用浮层时保持可见

打字时，如果 Hyprland 隐藏了鼠标指针，Omacy 默认会重新遮挡窗口。以下两项默认关闭，开启后也只在鼠标留在窗口内时生效。

- **鼠标停在窗口内时，打字也保持显示**。英文直输、选字上屏后和停顿时，窗口都保持可见。
- **输入法组字时暂停遮挡**。只想在组字、选字时临时揭开窗口，开启这一项即可，前一项保持关闭。[Fcitx 5、IBus 和 Kime 兼容说明](docs/development.md#input-methods)

如果调用操作环时窗口被遮住，可以把操作环加入「不触发遮挡的应用和浮层」。Omarchy 版 OpenLogi 操作环可直接填 `layer:openlogi-omarchy-actions-ring`。其他浮层标识可用 `hyprctl layers` 查询。例外只让鼠标下方原本可见的窗口保持显示，已经遮住的窗口不会被揭开。

## 升级

插件重载或渲染模块重新连接时，受保护的内容可能短暂显示。请在私密环境中更新。

```sh
omarchy plugin update io.github.infinifar.omacy &&
  python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py
```

加载失败时，安装脚本会尝试恢复原模块。升级成功后，也可以单独回退渲染模块，保留新版面板和个人设置。

```sh
python3 -I ~/.config/omarchy/plugins/io.github.infinifar.omacy/install.py --rollback
```

## 常见问题

| 现象 | 处理方法 |
| --- | --- |
| 提示渲染后端不可用 | 运行 `hyprctl plugin list`。找不到 Omacy 就重新执行安装第 2 步，已加载则在设置里点击「重新连接」。 |
| 更新后仍显示旧面板 | 解锁桌面后运行 `omarchy restart shell`。这会重启整个 Omarchy shell。 |
| 系统更新后提示 ABI 不匹配 | 用 `hyprctl version` 和 `pkg-config --modversion hyprland` 核对版本。运行中的 Hyprland 与头文件必须来自同一构建。其他 Hyprland 版本需要对应的 Omacy 兼容版。 |

<details>
<summary>卸载</summary>

如果设置过自动加载，请先从 `hyprland.lua` 删除 Omacy 的加载行，再执行以下命令。若模块已经卸载，可跳过第二条。

```sh
omarchy plugin disable io.github.infinifar.omacy
hyprctl plugin unload "$HOME/.local/lib/omacy/omacy.so"
omarchy plugin remove io.github.infinifar.omacy
rm -i -- "$HOME/.local/lib/omacy/omacy.so" "$HOME/.local/lib/omacy/omacy.previous.so"
```

以上命令会保留个人规则和开关状态，分别位于 XDG 配置目录和状态目录的 `omacy` 子目录。

</details>

Omacy 通过本地 Unix 套接字通信，运行时无需联网。不同缩放比例的实体多屏和硬件直接扫描输出仍待实机验证。

[开发、测试与翻译](docs/development.md) · [MIT 许可证](LICENSE) · 顶栏交互参考了 [Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight)。
