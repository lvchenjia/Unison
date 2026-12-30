# MultiVol —— 让 macOS 多输出设备重新拥有音量控制

macOS 的「多输出设备」（Multi-Output Device）只是把同一路音频分发给多个真实声卡，它自己没有任何音量属性，所以系统音量滑块和键盘音量键都会失效。

MultiVol 是一个菜单栏小工具：它不试图去改多输出设备的音量（那不存在），而是**同时修改它背后每个真实子设备的音量**，从而得到一个可用的「总音量」，并重新接管键盘上的音量键、静音键和屏幕 HUD。

当前这台 Mac 已经装好：`/Applications/MultiVol.app`（源代码在本目录）。

---

## 界面：复刻控制中心的「声音」面板

左键点击菜单栏喇叭图标，弹出的面板按 macOS 控制中心「声音」面板 1:1 复刻（298pt 宽）：

- 顶部标题 **「声音」**
- 一条**胶囊形音量滑块**（细描边、左侧内嵌小喇叭图标、白色填充 + 圆形白色滑块拇指）；这是原版系统里多输出设备下被禁用置灰的那条滑块，现在可以真正调节。不可调时显示为系统的禁用样式（浅灰胶囊 + 灰色图标）
- **选中「多输出设备」时，滑块下方额外出现每只子设备各自的同款滑块（共 1 + n 条：总音量 + n 只子设备）**；选中单个输出设备时始终只有一条滑块
- 分隔线 + **「输出」**小标题
- 输出设备列表（圆角悬停高亮；26pt 圆形图标：当前输出为**蓝色实心圆 + 白色喇叭图标**，其余为灰色圆；内置 Mac mini 使用 macmini 图标）：
  - 点击任意一行即可切换系统输出（和系统面板行为一致）
  - 选中「多输出设备」时，顶部滑块控制 MultiVol 合成的总音量
  - 选中普通设备（EDIFIER M16+ / UGREEN / Mac mini 扬声器）时，顶部滑块直接控制该设备自身的音量
- 分隔线 + 底部 **「声音设置…」**：跳转到系统的「声音」设置面板
- 面板使用系统 `popover` 材质、无尖角、紧贴菜单栏下沿弹出（与图标零间距），点击面板外或按 Esc 自动收起
- **右键菜单栏图标**：`设置…`（打开 MultiVol 自己的设置窗口）、`退出 MultiVol`

**MultiVol 设置窗口（右键 → 设置…）**：系统分组表单样式

- 音量键：接管音量键开关、辅助功能授权提示（需要时）、`⇧⌥` 微调说明
- 启动：登录时自动启动
- 设备平衡：多输出设备下每只子音箱的独立音量（主面板滑块按此比例同步缩放所有子设备）
- 设备：当前多输出设备 / 系统输出、打开音频 MIDI 设置、切换回多输出设备

**HUD（按音量键时出现）**：按 `OSDUIHelper` 逆向结果复刻——200×200pt、18pt 圆角的磨砂方块（`NSVisualEffectView` 直接作为窗口 contentView，behind-window、active、私有 material 26，40×40 圆角 mask；窗口层级 2005，水平居中、距屏幕底 140pt）；扬声器图标使用系统自带的 `Volume.pdf` / `Mute.pdf`（170×170pt）；底部 16 格 10×8pt 音量条（距左/右/底各 20pt）：当前音量对应的格子（从左起）为 1pt 描边空心格，其余为实心条。停留 1.05 秒后以 0.68 秒线性淡出（实测时序）。

**菜单栏图标**：`speaker.wave.3.fill` 的 variableValue 模板图，按音量点亮波形（低于 0.4 一格、0.4–0.7 两格、0.7 以上三格，未点亮的波形保持浅灰），静音显示 `speaker.slash.fill`。

## 已实现的功能

- **输出设备切换**：面板列表列出所有真实输出设备（排除虚拟设备），点击即切换系统输出
- **多输出设备总音量**：选中多输出设备时，顶部滑块按固定比例同时缩放所有子设备
- **普通设备音量**：选中单个设备时，顶部滑块直接控制该设备（与系统面板一致）
- **设备平衡**：设置窗口内可单独微调每只子音箱的相对响度（主音量会保持该比例）
- **键盘音量键接管**：仅当系统输出是多输出设备时，音量加 / 减 / 静音键直接控制多输出设备，带复刻的系统 HUD；按住 `⇧⌥` 为 1/64 微调步进；输出切到单个设备时音量键交还系统
- **状态同步**：手动拖动子设备、拧音箱旋钮、或在应用外切换输出后，状态自动跟随
- **状态持久化**：重启应用后恢复上次的主音量与平衡比例
- **登录时自动启动**（设置窗口内开关）
- **多输出设备增删自动识别**（监听 CoreAudio 设备变化）

## 使用方法

1. 启动 `MultiVol.app`（菜单栏出现喇叭图标）。
2. 左键点击图标打开「声音」面板：顶部滑块调音量；「输出」列表切换设备；底部「声音设置…」打开系统的声音设置。
3. 首次使用（或重新构建后）需要授予**辅助功能**权限：右键图标 → 设置… →「去授权…」，在 系统设置 → 隐私与安全性 → 辅助功能 中打开 MultiVol 开关，并按系统提示输入密码 / Touch ID 确认。
4. 授权后，当系统输出为多输出设备时键盘音量键直接可用（音量加 / 减 / 静音，`⇧⌥` 微调）。

> 退出应用后，各子设备会停留在最后的音量上（系统仍无法用音量键直接调整个多输出设备）。需要长期使用时建议在设置里打开「登录时自动启动」。

## 工作原理

```
键盘音量键 / 面板顶部滑块（选中多输出设备时）
        │
        ▼
   MultiVol（菜单栏应用）
        │  按比例计算每个子设备的目标音量
        ├──► EDIFIER M16+（USB，主音量属性可写）
        └──► Mac mini 扬声器（内置，主音量属性可写）
```

- 用 `kAudioAggregateDevicePropertyComposition` 的 `stacked == 1` 识别多输出设备，用 `kAudioAggregateDevicePropertyFullSubDeviceList` 取得子设备列表。
- 子设备音量：优先写输出作用域的 Main 元素（element 0）；若设备只暴露声道音量（例如 UGREEN USB Audio），则逐个写声道元素。
- 音量键：用 `CGEventTap` 拦截 `NX_SYSDEFINED` 事件（`NX_KEYTYPE_SOUND_UP / SOUND_DOWN / MUTE`），不依赖具体键盘布局。
- 主音量 `m` 与每个设备的相对比例 `r_i` 分开保存，实际写入 `m × r_i`。这样先调好两只音箱的平衡后，调主音量不会破坏平衡。
- 子设备本身不支持软件音量时（例如纯数字固定的 HDMI 设备），设置窗口会标注「不可调」。

## 从源码重新构建

```bash
cd ~/Desktop/MultiVol
./test.sh        # 运行逻辑、布局与状态机测试
./build.sh
open build/MultiVol.app
```

或安装到「应用程序」：

```bash
rm -rf /Applications/MultiVol.app
cp -R build/MultiVol.app /Applications/
```

注意：应用使用 ad-hoc 签名。**重新构建会改变签名**，macOS 的辅助功能授权会失效（设置窗口会重新显示「去授权…」）。重新授权即可，必要时先执行：

```bash
tccutil reset Accessibility local.multivol
```

## 文件结构

全部界面已迁移到 AppKit，不依赖 SwiftUI / Combine。

| 文件 | 作用 |
| --- | --- |
| `Sources/main.swift` | 应用入口 |
| `Sources/AppDelegate.swift` | 状态栏项、右键菜单、HUD 生命周期、权限与事件 tap 协调 |
| `Sources/AudioControl.swift` | CoreAudio 原始封装：设备枚举、多输出识别、音量读写 |
| `Sources/AudioBackend.swift` | 音频后端协议与 CoreAudio 实现、监听 token |
| `Sources/VolumeState.swift` | 主音量/比例/静音/步进/恢复等纯逻辑 |
| `Sources/VolumeModel.swift` | 核心状态机、输出与状态同步、持久化、按键处理 |
| `Sources/VolumeFeedback.swift` | 系统反馈音播放（按需加载） |
| `Sources/VolumeKeyTap.swift` | `CGEventTap` 音量键拦截 |
| `Sources/LaunchAtLogin.swift` | 登录项（`SMAppService`） |
| `Sources/Components.swift` | `CapsuleSliderView: NSControl`（自绘滑块） |
| `Sources/SoundPanelLayout.swift` | 面板与滑块纯几何计算 |
| `Sources/SoundPanelView.swift` | 面板内容视图、输出设备行、文本按钮 |
| `Sources/SoundPanelController.swift` | 面板窗口、定位、外部点击/Esc、懒创建与释放 |
| `Sources/SettingsView.swift` | AppKit 设置表单 |
| `Sources/SettingsWindowController.swift` | 设置窗口宿主，关闭即释放 |
| `Sources/HUD.swift` | HUD 窗口与绘制（`NSVisualEffectView` material 26、Volume.pdf、16 格音量条） |
| `Sources/MenuPanel.swift` | 无尖角、无边框的菜单栏弹出面板 |
| `Tests/main.swift` | 逻辑、布局、状态机测试 |
| `test.sh` | 编译并运行测试 |
| `build.sh` | 构建 + ad-hoc 签名脚本 |
| `docs/系统逆向分析.md` | ControlCenter 声音面板与 OSDUIHelper HUD 逆向记录 |
| `docs/应用说明.md` | 应用架构、界面规格、数据与构建说明 |

## 常见问题

- **设置窗口显示「需要“辅助功能”权限才能接管音量键」**：右键图标 → 设置… → 点「去授权…」，在系统设置列表里打开 MultiVol 开关并输入密码 / Touch ID 确认。仅在未授权且开关开启时每秒检测，授权后停止轮询并自动接管，不需要重启。
- **某个子设备显示「不可调」**：该设备没有暴露可写的软件音量属性，只能用它自己的硬件旋钮 / 遥控器调节。
- **选中普通设备后音量键没接管**：这是预期行为——应用刻意不拦截，音量键由系统控制那个设备。在「输出」列表点「多输出设备」切回后自动恢复接管。
- **想彻底卸载**：退出 MultiVol，删除 `/Applications/MultiVol.app` 和 `~/Desktop/MultiVol`；可选执行 `defaults delete local.multivol` 清除保存的状态。


## 文档

- [系统逆向分析](docs/系统逆向分析.md)
- [应用说明](docs/应用说明.md)
