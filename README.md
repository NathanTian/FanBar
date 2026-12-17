# FanBar

Mac 菜单栏上的风扇控制和系统监控小工具。睡眠前把风扇交还系统，唤醒后按你的设置重新接管。

*A small macOS menu bar app for fan control and system monitoring. It hands the fans back to macOS before sleep and takes over again after wake. The interface is in Chinese.*

<p>
  <img src="docs/dark.png" width="32%" alt="深色主界面，风扇处于曲线模式">
  <img src="docs/light.png" width="32%" alt="浅色主界面，风扇处于自动模式">
  <img src="docs/settings.png" width="32%" alt="设置页，每项内容都可以单独开关">
</p>

截图使用示例数据。

## 功能

- **风扇控制**：自动、固定转速、温度曲线三种模式。曲线可以直接拖动，也有静音、平衡、强冷三个预设。
- **系统监控**：温度、CPU 与内存占用、CPU 和内存 Top 5、网速、磁盘空间、电池与整机功耗。每一项都能在设置里单独开关。
- **外观**：深浅色、窗口材质、背景色和 6 种强调色。

## 支持的机型

- macOS 14 或更高版本；液态玻璃效果需要 macOS 26。
- 只在 **14 英寸 MacBook Pro（M1 Pro，MacBookPro18,3）** 上实际用过。其他机型的温度传感器名称可能不同，「传感器明细」也许会缺项。
- 没有风扇的 Mac（如 MacBook Air）只能看监控，不能安装后台服务。

在别的机型上试过的话，欢迎提 issue 说一声结果。

## 安装

1. 从 [Releases](https://github.com/NathanTian/FanBar/releases) 下载 DMG，把 FanBar 拖到「应用程序」后打开。目前只提供 Apple 芯片版本，已通过 Apple 公证。仅使用监控功能无需安装服务。
2. 到这里已经能看监控。要控制风扇，再在终端安装后台服务：

```bash
sudo /Applications/FanBar.app/Contents/Resources/install.sh
```

更新应用后也要用新应用内的安装脚本更新服务。应用装在其他位置时，请用面板里的「拷贝升级命令」或「拷贝安装命令」取得实际路径。退出菜单栏应用不会停止后台服务。要停止手动控制，请先选「自动」并确认风扇已经交还系统。

安装脚本会先检查硬件，再停止正在运行的后台服务 `com.nathan.fancontrold`，核实风扇处于自动模式后再替换文件。升级保留原配置，新服务会按保存的设置工作。如果旧服务未能停止或无法确认风扇已交还，安装会中止。若新版启动失败，脚本会在确认新服务停止并交还风扇后尝试恢复备份。遇到错误请保留终端输出的备份目录，检查后台服务及风扇实际状态。

如果装了其他风扇控制软件，请先关掉它们的风扇控制，否则会互相抢。

## 卸载

```bash
sudo /Applications/FanBar.app/Contents/Resources/uninstall.sh
```

仅在确认卸载成功后把 FanBar 移到废纸篓。卸载会删除服务配置，升级无需卸载。

## 安全

调整风扇有风险，请自行承担。FanBar 做了这些限制：

- 转速只会在硬件报告的最低和最高值之间。
- CPU 或 GPU 温度达到 95℃、没有 CPU 温度或运行中曾读到的 CPU/GPU 测点丢失时，固定和曲线模式都尝试交还系统。全部测点恢复且连续两次采样低于 85℃ 后才重新接管。
- 风扇数据不完整或部分写入失败时，尝试将所有风扇交还系统。逐台回读模式，未确认时显示错误并在下一轮重试。睡眠和正常退出时也会尝试交还并进行有限次重试。
- 设置提交中、与后台失去连接、后台版本过旧或不能确认风扇模式时，界面会显示相应提示。重新连接后按后台实际配置刷新。

写入风扇转速需要 root 权限，所以控制部分是一个单独的后台服务 `fancontrold`。它只通过本机套接字接收指令，只有管理员账户能连接。这也意味着，以管理员账户运行的其他程序同样可以修改风扇设置。

FanBar 不联网，也不收集任何数据。

## 代码结构

| 目录 | 内容 |
|:--|:--|
| `Sources/FanBar` | 菜单栏 App（SwiftUI） |
| `Sources/fancontrold` | 以 root 运行的后台服务 |
| `Sources/FanCore` | 两者共用：读写 SMC、传感器、曲线计算 |
| `scripts` | 编译、安装、卸载、公证、绘制图标 |

## 自己编译

需要 Xcode 26 或更高版本。

```bash
git clone https://github.com/NathanTian/FanBar.git
cd FanBar
swift test
python3 scripts/test-install.py
scripts/build.sh
open dist/FanBar.app
```

Swift 测试使用模拟风扇，安装脚本测试使用临时目录和模拟服务，均无需管理员权限。只读硬件检查可执行 `dist/FanBar.app/Contents/MacOS/fancontrold --check-hardware`。本地构建使用临时签名。

发布签名版本需要 Apple 开发者团队，并在 Xcode 里登录账户：依次运行 `scripts/release.sh prepare TEAM_ID`、`submit`、`finish`。

## 致谢

温度传感器的对照关系参考了 [Stats](https://github.com/exelban/stats) 等社区项目。

## 许可证

[MIT](LICENSE)
