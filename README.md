<img src="Resources/modaTile.png" width="104" alt="modaTile 应用图标">

# modaTile

按住 **⇧** 拖动窗口标题栏，把指针移到布局面板中的小格上。看到落位预览后松开鼠标，窗口就会移到选中的位置。

[下载最新版](https://github.com/ModaInnovation/modatile/releases/latest) · [构建记录](https://github.com/ModaInnovation/modatile/actions/workflows/macos.yml)

modaTile 是一款免费的原生 Mac 菜单栏工具，适用于配备 Apple 芯片、运行 macOS 15 或更高版本的 Mac。界面支持简体中文和英文，跟随系统语言。

## 安装和授权

打开 DMG，将 modaTile 拖入「应用程序」并启动。当前版本使用项目专用自签名证书，尚未通过 Apple 公证。若系统拦截首次启动，可在「系统设置 → 隐私与安全性」中确认「仍要打开」。

在设置页中移动指针可以试选布局。控制其他 App 的窗口需要系统授权，点击「打开系统设置」并按界面指引操作。

- macOS 27.3 及以上，进入「系统与 App 保护覆盖」，点「＋」添加 modaTile。可选择允许控制的 App，也可在了解权限范围后选择「覆盖系统保护」允许控制所有 App。
- macOS 27.0 至 27.2，进入「设备控制和数据访问」。较早版本进入「辅助功能」。开启 modaTile 后回到设置页，必要时按系统提示重新启动应用。

## 常用操作

| 操作 | 用法 |
| --- | --- |
| 拖动布局 | 按住 ⇧ 拖动标题栏，或在拖动途中按住 ⇧。指针移到其他屏幕时，布局面板跟到该屏。 |
| 自由拖动 | 先松开 ⇧，继续移动窗口。 |
| 键盘布局 | 按 ⌃⌥T，在当前窗口所在的屏幕上用方向键选择，按回车确认。也可直接点选小格。 |
| 取消 | 按 Esc。拖动过程中在小格之外松开鼠标也会尝试恢复原位。 |
| 撤销 | 按 ⌃⌥Z 或在菜单栏选择「撤销上次布局」。手动移走窗口后会保留新位置。 |

对半、左宽、右宽、四角和填满共提供 11 个位置。刚放好半屏或宽窄分区的窗口时，在同一屏幕上布置另一个窗口，蓝点会提示可配对的区域。窗口间距可调为 0 至 32 点。App 自身的最小尺寸和调整步长可能影响最终大小。请先退出全屏再排列窗口。

从菜单栏打开设置，可更改拖动修饰键、录制快捷键和设置登录时启动。预览在本机绘制，应用使用辅助功能接口读写窗口位置和尺寸。

## 软件更新

Sparkle 默认每天检测更新。也可在菜单栏或「设置 → 更新」点击「检测更新」。有新版本时选择「安装并重启」，应用会验证更新签名并安装。

## 本机开发

使用 Swift、AppKit、SwiftUI 和 Sparkle 2.11.0。需要 Apple 芯片 Mac 和带 macOS 26 SDK 的 Xcode 26.3 或更新的开发工具。

```bash
bash Tests/run.sh
./setup-signing.sh
./build.sh
```

测试与打包脚本会下载并校验 Sparkle。首次构建执行签名初始化，后续直接运行构建脚本。签名材料默认保存在 `~/agent-output/secrets/modaTile/build`，应用和 DMG 位于 `~/agent-output/apps/modaTile`。可通过 `MODATILE_SIGNING_DIR` 和 `MODATILE_OUTPUT_DIR` 覆盖路径。

## 发布

GitHub Actions 对分支推送和 PR 并行运行测试和编译，用临时证书和更新密钥演练签名、DMG、首发、升级、清单防篡改和版本回退保护。main 的验证产物保留 7 天。手动运行 macOS 工作流也可演练打包。

在通过检查的 main 提交上推送递增的 `v主版本.次版本.修订号` 标签。工作流核对仓库和提交，按 SHA-256 校验同一提交的主分支产物，未命中则重新测试编译。首版版本取自 Resources/Info.plist，后续由标签和已验签的上一版 appcast.xml 确定版本与构建号。应用签名后，用独立 Ed25519 密钥签署 DMG 和更新清单。上传到 GitHub Release 草稿并比对文件摘要后公开。

`macos-release` 环境限定版本标签，使用环境密钥 `MODATILE_KEYCHAIN_BASE64`、`MODATILE_KEYCHAIN_PASSWORD` 和 `SPARKLE_PRIVATE_KEY`。独立发行需要配置自己的仓库 ID、Bundle ID、签名证书指纹、Sparkle 公钥、更新地址和对应的发布测试。

## License

[Apache License 2.0](LICENSE)
