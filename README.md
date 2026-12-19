# 小鲸鱼娘桌宠 · Whale Girl HUD

许可提示：该形象源自 B 站 UP 主「上善无形」2025 年 6 月创作的原创角色「溟月」，经 ZipZipPipe 二创为女仆装鲸鱼娘，整体以 CC BY-NC-SA 4.0 授权（需署名、禁商用、衍生需同协议开放）。

透明底的女仆装小鲸鱼娘桌宠。**Windows Desktop 下是一个独立于 Harness 窗口的原生桌面窗口**：始终置顶、可拖到桌面任意位置（包括 Harness 窗口之外、跨显示器和多屏），点击显示额度与运行状态。其他平台和 `dsh web` 仍使用 Harness 页面内的悬浮挂件。

## 功能（Windows Desktop）

- **真正的桌面悬浮**：插件启用后自动出现；透明无边框、始终置顶、不在任务栏显示。按住小鲸鱼娘可直接拖到桌面任意位置（选择 `Lock position` 后拖动被禁用），Harness 最小化或遮挡都不影响她悬浮。
- **第一版动效**：上下轻微漂浮（有 Agent 运行时浮动加快），脚边绿色脉冲小点显示工作状态，人物带轮廓悬浮阴影和地面接触阴影。
- **位置记忆**：拖动后的位置与锁定状态保存在 `%LOCALAPPDATA%\whale-girl-hud\pet-window.json`，下次启动/重新启用插件时恢复并限制在当前显示器范围内。
- **左键点击查看额度（英文气泡）**：气泡显示 `Credit ¥…`、赠送余额、`● Working` / `○ Idle` 和 `Updated HH:mm`；气泡 12 秒后自动收起。
- **右键菜单**：右键点击小鲸鱼娘弹出与 Credit/To-do 卡片同风格的深色圆角菜单，包含两个选项：`Show to-do list` / `Hide to-do list`（显示/隐藏 To-do 面板）和 `Lock position` / `Unlock position`（固定/解锁位置）。选择 `Lock position` 后不能拖动；再次选择 `Unlock position` 恢复拖动。锁定状态持久保存；左键点击仍可查看额度。
- **To-do**：从右键菜单选择 `Show to-do list` 在她头顶打开 `To-do` 面板，再选 `Hide to-do list` 收起；输入任务后按 Enter 或点 `Add` 添加；勾选 CheckBox 即完成并移除该条；面板右上角 `×` 也只收起面板。未完成事项保存在 `%LOCALAPPDATA%\whale-girl-hud\todos.json`，重启/重载保留。
- **运行状态**：有 Agent 正在运行显示「● Working」，否则显示「○ Idle」。状态每 5 秒从 Host 读取。
- **刷新**：余额由 Host 每 30 秒最多查询一次（缓存）；气泡打开时立即读取缓存。
- **关闭气泡**：Credit 卡片右上角 `×` 只关闭额度气泡，不会关闭小鲸鱼娘。要退出桌宠，在 Plugins 里禁用本插件或重启 DSH。
- **不重复显示**：Windows Desktop 下不再注册页面内的悬浮挂件。macOS / Linux Desktop 与 `dsh web` 仍保留页面内挂件（可在 Harness 窗口内拖动，位置保存在浏览器 localStorage）。

## 系统要求

```json
"engines": { "dsh": ">=0.3.0-rc.4 <0.4.0" }
```

Windows 10/11，使用系统自带的 Windows PowerShell 5.1 + WPF 绘制桌面窗口，无需安装 Node/Python/Electron 额外运行时，也不加载远程页面。

## 安装

### 方式 A：tarball / GitHub Release

把 `whale-girl-hud-1.7.1.tgz` 发给对方，或直接用 Release 资产：

```text
https://github.com/wrh-byte/Whale-girl-hud/releases/download/whale-girl-hud-v1.7.1/whale-girl-hud-1.7.1.tgz
```

- **DSH Desktop**：Settings → Plugins → 安装入口，填入 tarball URL 或绝对路径；
- **CLI**：
  ```sh
  dsh plugin --profile desktop add "https://github.com/wrh-byte/Whale-girl-hud/releases/download/whale-girl-hud-v1.7.1/whale-girl-hud-1.7.1.tgz"
  ```
- **Agent 安装**：让启用 `plugin_manager` 的会话执行 `install_bundle`，target 填 tarball 地址。

安装/启用后桌面右下角会出现桌宠窗口。若从旧版本升级，先移除旧插件再安装，或直接更新 Release。

### 方式 B：GitHub 源

```text
https://github.com/wrh-byte/Whale-girl-hud
```

Desktop 用户在 Settings → Plugins 的 Add plugin 里填仓库地址。插件是纯 JS + PowerShell 脚本，无需构建。

## 隐私

- Host 半（`index.js`）只调用 DSH 自带的 `ctx.deepseekAccount.getState()` / `getBalance()` 读取账号额度，调用 `ctx.agents.list()` 读取 Agent 的 `status`。
- Host 在 `127.0.0.1` 上开一个随机端口的本地状态接口，路径带随机 token，仅供本机桌宠进程读取；不监听外网，不上传任何数据到第三方，不写日志。
- 桌面窗口由包内 `desktop-pet.ps1` 使用系统 PowerShell/WPF 绘制，图片是包内 `assets/pet.png`；没有远程页面、遥测或统计。
- 非 Windows 时 Host 半不启动任何进程。

## 结构

```text
whale-girl-hud/
  package.json          DSH bundle + client 声明
  cordis.patch.yml      Host 行
  index.js              Host：本地状态接口 + 启动/清理桌面窗口
  desktop-pet.ps1       Windows WPF 透明置顶桌宠窗口（UTF-8 BOM）
  client.js             Windows Desktop 跳过页面内挂件；其他平台保留挂件
  assets/icon.png       插件图标
  assets/pet.webp       透明底立绘（页面内挂件使用）
  assets/pet.png        透明底立绘（WPF 桌面窗口使用）
  locale/               插件标题/描述（中/英）
```

## 卸载

- Plugins 页对应插件的 Remove；或
  ```sh
  dsh plugin --profile desktop remove whale-girl-hud
  ```

卸载/禁用时 Host 会自动结束桌宠 PowerShell 进程并关闭本地状态接口。

## 许可

- 代码：MIT，见 [LICENSE](LICENSE)。
- 立绘：角色「溟月」由 B 站 UP 主「上善无形」于 2025 年 6 月创作；女仆装鲸鱼娘二创由 ZipZipPipe 完成。整体以 [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/) 授权：需署名、禁止商用、衍生作品需以同协议开放。立绘不在代码的 MIT 许可范围内。
- 这是非官方 fan-made 插件，与 DeepSeek 官方无关。
