# Omacy 窗口隐私插件设计

Omacy 让并排工作的 Agent 继续运行。指针移到编辑器时，旁人看不清 Agent 窗口里的文字。将指针移回 Agent，用户可以按原样阅读、选择文字和滚动。保护范围是本地显示器上的窗口内容。截图、录屏和屏幕共享不在保证范围内。

## 已核对的环境

2026-12-08，本机运行 Omarchy 4.6.0、Quickshell 0.3.2 和 Hyprland 0.57.2（`11cbc6c`），窗口透明度模式为 `glassy`。`hyprctl -j clients` 显示独立 Agent 的 `class` 和 `initialClass` 均为 `org.omarchy.agent`，使用原生 Wayland。只连接了一台缩放为 1 的显示器。

## Shell 与合成器各自负责什么

- **Shell 界面使用 QML。** 一个 `bar-widget` 提供总开关，一个同 ID 的 `service` 管理配置、请求状态和后端确认。所有屏幕上的按钮共享此状态。按钮区分关闭、保护已启用、后端不可用。插件自带中英文文案。
- **保护名单按当前 app-id / class 精确匹配。** 配置示例只列 `org.omarchy.agent`。用户可以增删条目，空表清除保护。普通终端里的进程名、命令行和窗口标题不参与匹配。独立弹出的顶层窗口按它自己的 class 匹配。
- **由 Hyprland 判定指针下方实际可见的窗口。** 指针移动、窗口覆盖关系改变、窗口关闭、所在工作区或输出变化时都需要重新判定。指针静止时保持现状，直到几何或遮挡变化。若前景浮窗盖住了目标的一部分，指针停在浮窗上时，下方目标仍应遮挡。即使前景浮窗本身半透明，也不能透出下方目标的文字。
- **在目标窗口自己的绘制次序内处理内容。** 先检验主窗口内容能否强模糊到不可读，同时处理其子表面及 XDG 菜单弹窗。在准确性或渲染成本不合适时，采用与主题协调的磨砂替代画面，遮挡状态的像素不含原文字。移回时走原有绘制路径，不回写应用透明度、Glassy 配置或键盘焦点。
- **关闭与失效。** 关闭开关时，对先前受保护的可见窗口请求重绘。停用插件或关闭 shell 后释放效果。后端缺失、ABI 不匹配或规则未生效时，界面显示实际状态。保持最后一份已生效的有效规则，并提示无效编辑。运行期间只需本机通信。
- **首次启用与重启。** 建议在用户首次明确启用 Omacy、且渲染后端就绪时，立即保护名单中的窗口。之后记住用户最后一次手动开关选择。重新登录、重启 shell 或热重载时恢复该选择，并在后端确认生效后更新指示。安装和编译本身不改变桌面。

## 方案与语言

| 路径 | 能做什么 | 对 Omacy 的影响 |
| --- | --- | --- |
| Quickshell QML 和现有窗口规则 | QML 可读窗口列表、使用 layer-shell、请求背景模糊，也可画出点击穿透的面板 | layer-shell 只提供桌面层级，无法把面板绑定到任意外部窗口的绘制次序。全局后处理和手工剪裁在浮窗、动画及半透明遮挡下无法可靠隔离内容 |
| QML 加小型 Hyprland C++ 组件 | 使用合成器的窗口命中检测、逐窗口绘制和重绘接口；状态栏、服务和配置仍在原生 shell 中 | 最短的原生接口路径。用户须单独加载与 Hyprland 构建兼容的组件，升级后可能需要重编译 |
| QML、C++ 桥接加 Rust | 仍通过同一套 Hyprland C++ 接口，Rust 可以实现独立的规则或算法 | 需要额外维护跨语言接口和两套构建工具。首版的名单规则很小，性能和隐私效果主要取决于合成器绘制路径 |

建议先在一个隔离的测试场景验证 C++ 接口。通过测试再确定具体的绘制路径。上游窗口变换器明示仅覆盖主绘制过程，XDG 菜单、窗口关闭的淡出快照、全屏直接扫描输出都要单独验证。现有 Glassy 可以为替代画面提供背景质感，隐私性由消除文字像素保证。

参考了 Privacy Spotlight 的交互。其遮罩按显示器组织，Omacy 的遮挡必须随目标窗口参与合成。[Privacy Spotlight](https://github.com/grainfire/omarchy-privacy-spotlight) · [Quickshell layer-shell](https://quickshell.org/docs/types/Quickshell.Wayland/WlrLayershell/) · [Hyprland 0.57.2 窗口变换器](https://github.com/hyprwm/Hyprland/blob/v0.57.2/src/render/transformer/Transformer.hpp) · [窗口绘制顺序](https://github.com/hyprwm/Hyprland/blob/v0.57.2/src/render/Renderer.cpp) · [插件 ABI](https://github.com/hyprwm/Hyprland/blob/v0.57.2/src/plugins/PluginAPI.hpp)

## 实施顺序与验收

1. **先验证像素和输入。** 使用两个只含合成文字的目标窗口和一个普通编辑器，比较有无保护时的画面。在相同背景上切换目标中的两组文字，确认磨砂遮罩不携带字形。真实模糊须另外检验大字号和高对比代码。记录保护模式与适用边界。
2. **接入原生 QML。** 读取名单、连接本地后端、接收应用成功的确认，再更新状态栏。验证空名单、错误配置、开关、多栏实例、后端未加载及热重载。
3. **验证层级和生命周期。** 覆盖静止悬停、键盘独立切焦点、点击与滚动、两个目标、半透明非目标浮窗、移动缩放、最小化、工作区切换和不同缩放的多屏。指针移入、移出都比较输入焦点及背景 Glassy。使用测试窗口检查每帧过渡、菜单和关窗残影。把隔离环境结果和用户桌面的实测分别记录。
4. **分发。** 独立插件 ID 为 `io.github.infinifar.omacy`，仓库为 `Infinifar/Omacy`。根目录提供清单、QML、示例配置、安装与回退步骤以及经作者确认的许可证。只读清单验证通过后执行 QML lint、原生构建和适用测试。市场提交需要作者核对最终清单，维护者审核后才会上架。[市场发布指南](https://plugins.omarchy.org/publish.html) · [提交约定](https://github.com/omacom/omarchy-plugin-marketplace/blob/main/SUBMISSION.md)
