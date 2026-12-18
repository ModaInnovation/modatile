<h1 align="center">
  <img src="Resources/modaTile.png" width="80" alt=""><br>
  modaTile
</h1>

<p align="center">
  <strong>Mac 原生窗口布局工具</strong><br>
  适用于配备 Apple 芯片、运行 macOS 15 或更高版本的 Mac。免费开源。
</p>

<p align="center">
  <a href="https://github.com/ModaInnovation/modatile/releases/latest"><strong>下载 Mac 版</strong></a> ·
  <a href="https://github.com/ModaInnovation/modatile/actions/workflows/macos.yml">构建记录</a> ·
  <a href="README.md" lang="en">English</a>
</p>

按住 **⇧** 拖动窗口标题栏，把指针移到布局面板中的小格上。看到落位预览后松开鼠标，窗口就会移到选中的位置。试试把浏览器放在左侧 ⅔，再把备忘录放到右侧 ⅓。

<p align="center">
  <img src="Docs/layouts-zh-CN.webp" width="560" alt="modaTile 的六种布局，当前预览窗口占据屏幕左侧三分之二。">
</p>

[安装和授权](#安装和授权) · [常用操作](#常用操作) · [软件更新](#软件更新) · [本机开发](#本机开发)

## 安装和授权

从 [GitHub Releases](https://github.com/ModaInnovation/modatile/releases/latest) 下载并打开 DMG，将 modaTile 拖入「应用程序」并启动。当前版本使用项目专用自签名证书，尚未通过 Apple 公证。若系统拦截首次启动，可在「系统设置 → 隐私与安全性」中确认「仍要打开」。

modaTile 常驻菜单栏，界面按「系统设置 → 通用 → 语言与地区」中的首选语言顺序，选用最靠前的中文或英文。中文使用简体，未匹配时使用英文。

在设置页中移动指针可以试选布局。在目标 App 中按 ⌃⌥T。macOS 27.3 及以上可点「允许访问此 App」，仅请求该 App 的控制权限。早期版本点「打开系统设置」。

- macOS 27.3 及以上，进入「系统与 App 保护覆盖」，点「＋」添加 modaTile。可选择允许控制的 App，也可在了解权限范围后选择「覆盖系统保护」允许控制所有 App。
- macOS 27.0 至 27.2，进入「设备控制和数据访问」。较早版本进入「辅助功能」。开启 modaTile 后回到设置页，必要时按系统提示重新启动应用。

## 常用操作

| 操作 | 用法 |
| --- | --- |
| 拖动布局 | 按住 ⇧ 拖动标题栏，或在拖动途中按住 ⇧。指针移到其他屏幕时，布局面板跟到该屏。 |
| 自由拖动 | 先松开 ⇧，继续移动窗口。 |
| 键盘布局 | 按 ⌃⌥T，在当前窗口所在的屏幕上用方向键选择，按回车确认。也可直接点选小格。 |
| 临时对照 | 在布局面板按 Tab 或点「与窗口并排」。用 ↑ ↓ 选择参考窗，用 ← → 切换布局，按回车确认。 |
| 结束对照 | 按 ⌃⌥Z 或从菜单栏选「结束对照」。手动挪过的窗口保留新位置。 |
| 取消 | 按 Esc。拖动过程中在小格之外松开鼠标也会尝试恢复原位。 |
| 撤销 | 按 ⌃⌥Z 或在菜单栏选择「撤销上次布局」。手动移走窗口后会保留新位置。 |

左右、左宽、右宽、上下、四角和填满共提供 13 个位置，竖屏优先显示上下布局。请先退出全屏。遇到自定义标题栏，可以拖动空白处或按 ⌃⌥T。

窗口间距可调为 0 至 32 点。第二扇窗有过能放进互补区域的尺寸时，蓝点会提示该位置。尺寸未知时可直接选格试放。若实际间距不足，modaTile 会先把第二窗送回原位，再预览调整方案。确认后才会调整两扇窗，按 Esc 可取消。左右空间不足时可试试上下排列。按 ⌃⌥Z 可一起撤销这次调整。

### 自定义布局

在「设置 → 自定义」选中区域，按左右或上下继续分割。拖动分隔线，或输入百分比、固定任意一侧的点数。可以交换两侧或合并整组分区。模板自动保存在本机。「开发工作台」按扣除间距后的可用尺寸计算，左侧占 70%，右侧一列上方占 40%、下方占 60%。

拖到面板下方的当前模板可直接移动单窗。按 ⌃⌥T，再按 L 或点击「多窗布局」，选中分区后点选窗口。可用 ← → 选区，↑ ↓ 选窗，空格分配，Delete 清空分区，左右方括号切换模板。回车应用预览，Esc 取消。分区可以留空。窗口超出分区时会尝试整组回滚。按 ⌃⌥Z 恢复最近一组窗口，手动调整过的窗口保留新位置。

### 临时对照

在你要继续输入的主窗中按 ⌃⌥T，再按 Tab。列表显示同屏、同桌面上可操作的窗口，同一 App 的多份文档分开列出。悬停时会描出原窗边界。窗口重名或缺少标题时，点「点选原窗…」并直接点击目标窗口。蓝紫色预览是主窗，青色是参考窗。再按 Tab 返回单窗布局，按 Esc 取消。

确认后程序核对实际尺寸，必要时尝试一次修正，再将输入焦点交还主窗。若需要改变排列方向，会先请你确认。应用记住最近一次布局，下一次落位会替换这条撤销记录。撤销时会跳过已关闭、无法访问或手动调整过的窗口。

从菜单栏打开设置，可更改拖动修饰键、录制快捷键和设置登录时启动。应用使用辅助功能接口读写窗口位置和尺寸，进入对照列表时在本机读取窗口标题，无需录屏权限。

## 软件更新

Sparkle 默认每天检测更新。也可在菜单栏或「设置 → 更新」点击「检测更新」。有新版本时选择「安装并重启」，应用会验证更新签名并安装。

## 本机开发

使用 Swift、AppKit、SwiftUI 和 Sparkle 2.11.0。需要 Apple 芯片 Mac 和带 macOS 26 SDK 的 Xcode 26.3 或更新的开发工具。

```bash
git clone https://github.com/ModaInnovation/modatile.git
cd modatile
bash Tests/run.sh
./setup-signing.sh
./build.sh
```

测试与打包脚本会下载并校验 Sparkle。首次构建执行签名初始化，后续直接运行构建脚本。签名材料默认保存在 `~/agent-output/secrets/modaTile/build`，应用和 DMG 位于 `~/agent-output/apps/modaTile`。可通过 `MODATILE_SIGNING_DIR` 和 `MODATILE_OUTPUT_DIR` 覆盖路径。

<details>
<summary>维护者签名与发布流程</summary>

[GitHub Actions](.github/workflows/macos.yml) 对分支推送和 PR 并行运行测试和编译，用临时证书和更新密钥演练签名、DMG、首发、升级、清单防篡改和版本回退保护。main 的验证产物保留 7 天。手动运行 macOS 工作流也可演练打包。

在通过检查的 main 提交上推送递增的 `v主版本.次版本.修订号` 标签。工作流核对仓库和提交，按 SHA-256 校验同一提交的主分支产物，未命中则重新测试编译。首版版本取自 `Resources/Info.plist`，后续由标签和已验签的上一版 `appcast.xml` 确定版本与构建号。应用签名后，用独立 Ed25519 密钥签署 DMG 和更新清单。上传到 GitHub Release 草稿并比对文件摘要后公开。

`macos-release` 环境限定版本标签，使用环境密钥 `MODATILE_KEYCHAIN_BASE64`、`MODATILE_KEYCHAIN_PASSWORD` 和 `SPARKLE_PRIVATE_KEY`。独立发行需要配置自己的仓库 ID、Bundle ID、签名证书指纹、Sparkle 公钥、更新地址和对应的发布测试。

</details>

## 许可证

[Apache License 2.0](LICENSE)
