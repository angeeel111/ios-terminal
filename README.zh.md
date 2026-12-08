[English](README.md) | 中文

# Term

一个 iOS 上的终端模拟器，照着 Android 的 [Termux](https://termux.dev) 做：全屏的终端，键盘上方两排附加键，从左边缘拉出的
抽屉里放着几个会话。为 [hakios-alioth](https://github.com/xiongnemo/hakios-alioth)（Redmi K40 / POCO F3 / 小米 Mi 11X 上的
iOS 16.5）写的：那里应用可以启动程序，也可以有包管理器的前缀（`/var/jb`，Procursus：bash、apt）。目前只在这个移植上试过。

- **屏幕**：由 [libvterm](https://www.leonerd.org.uk/code/libvterm/) 0.3.3 维护——xterm-256color、真彩色、备用屏幕
  （vim、less、htop）、宽字符；用 Core Text 和系统等宽字体画，配色是 Termux 的。
- **Shell**：在伪终端里跑 `/var/jb/usr/bin/hakios-shell`（hakios-alioth 的包装：带一个这个 iOS 有的 locale 的 bash），
  没有就用前缀里的 bash，再没有就 `/bin/sh`。它退出后按回车再开一个。
- **附加键**（Termux 默认的两排）：`ESC / - HOME ↑ END PGUP` 和 `TAB CTRL ALT ← ↓ → PGDN`。CTRL 和 ALT 按一下对下一个键有效
  （Ctrl+C、Ctrl+D、Ctrl+Z……）。
- **会话**：从左边缘划进来打开抽屉；“New session”新建，点一个切换，向左划一个关掉它。
- **触摸**：点一下显示或收起键盘；捏合调字号（会记住）；上下拖动看滚出顶部的内容；长按出现粘贴和复制（复制屏幕上的文字）。
- 外接键盘：方向键、Escape、Tab、Home/End、Page Up/Down、Ctrl 和 Alt 组合键。

包名 `com.anzupop.ios.terminal`；最低 iOS 15.0。Objective-C 和 C，不用 Swift，没有 Xcode 工程。

## 安装

从 [Releases](https://github.com/xiongnemo/ios-terminal/releases) 下载 `.ipa`。它没有苹果签名。在移植上有两种装法：

- 放进 kit 的 `assemble` 生成的包里的 `apps` 文件夹（就是有 `启动.bat` / `start.bat` 的那个文件夹）：每次启动时电脑通过局域网装到手机上；
- 在手机上打开「IPA 安装」（IPA Installer）App，填 IPA 的下载地址（或者在 Safari /「文件」里打开 `.ipa` →「共享」→「IPA 安装」）。

它启动的 bash 和 apt 在用 `JB_ROOT=1` 编的移植系统镜像里（见 hakios-alioth 的 README，“Terminal”一行）。
移植默认把 iOS 的数据放在内存里，手机上装的应用重启后就没了；放在 `apps` 文件夹里的每次启动都会重新装上。

## 编译

```sh
./build.sh                                                   # macOS，用 Xcode（GitHub Actions 就是这么编的）
CC=xnu-clang SDK=$THEOS/sdks/iPhoneOS16.5.sdk ./build.sh     # 一个面向 iOS、用 ld64 链接的 clang，加一份 iPhoneOS SDK
```

产物是 `build/Term.ipa`，PATH 上有 `ldid` 时做 ad hoc 签名。每次推送 GitHub Actions 都在 macOS 上编一次，IPA 作为那次运行的
产物保存；打 `v<版本>` 标签时发布到 Releases，文件名 `Term-<版本>.ipa`。作者自己在 Windows 10 的 WSL 1（Debian）里编，
用 hakios-alioth 的工具链（`source xnu-env.sh` 之后的 `xnu-clang`）和 Theos 的 iPhoneOS 16.5 SDK。

## 许可

MIT（`LICENSE`）。Paul Evans 的 [libvterm](https://www.leonerd.org.uk/code/libvterm/) 0.3.3 也是 MIT 许可，在 `vterm/` 里
（`vterm/LICENSE`）。附加键的布局和配色照着 [Termux](https://termux.dev)。
