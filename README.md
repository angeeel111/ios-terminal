English | [中文](README.zh.md)

# Term

A terminal emulator for iOS in the manner of Android's [Termux](https://termux.dev): a full-screen terminal, two rows
of extra keys above the keyboard, several sessions in a drawer from the left edge. Made for
[hakios-alioth](https://github.com/xiongnemo/hakios-alioth) -- iOS 16.5 on the Redmi K40 / POCO F3 / Xiaomi Mi 11X --
where an app may start programs and the package manager's prefix (`/var/jb`, Procursus: bash, apt) can be there. It
has been tried on that port only.

- **The screen**: [libvterm](https://www.leonerd.org.uk/code/libvterm/) 0.3.3 keeps it -- xterm-256color, true colour,
  the alternate screen (vim, less, htop), wide characters; drawn with Core Text in the monospaced system font, in
  Termux's colours.
- **The shell**: a pseudo-terminal running `/var/jb/usr/bin/hakios-shell` (hakios-alioth's wrapper: bash with a
  locale this iOS has), else the prefix's bash, else `/bin/sh`. When it ends, Return starts it again.
- **Extra keys** (Termux's default rows): `ESC / - HOME ↑ END PGUP` and `TAB CTRL ALT ← ↓ → PGDN`. CTRL and ALT stay
  down for the next key (Ctrl+C, Ctrl+D, Ctrl+Z ...).
- **Sessions**: swipe in from the left edge for the drawer; "New session", tap one to switch, swipe one left to close
  it.
- **Touch**: tap to show or hide the keyboard; pinch to size the text (kept); drag through what scrolled off the top;
  long-press for Paste and Copy (the visible text).
- A hardware keyboard: arrows, Escape, Tab, Home/End, Page Up/Down, Ctrl and Alt combinations.

Bundle ID `com.anzupop.ios.terminal`; iOS 15.0 or later. Objective-C and C, no Swift, no Xcode project.

## Install

Download the `.ipa` from [Releases](https://github.com/xiongnemo/ios-terminal/releases). It is not signed by Apple.
On the port, either

- put it in the `apps` folder of the package the kit's `assemble` made (the folder with `start.bat`): it is installed
  at every boot, over your local network; or
- on the phone, open the **IPA Installer** app and give it the IPA's download link (or open the `.ipa` in Safari or
  Files and share it to IPA Installer).

The bash and apt it starts are in the port's system images built with `JB_ROOT=1` (see hakios-alioth's README,
"Terminal"). On the port iOS's data is in RAM by default, so an app installed on the phone is gone after a restart;
the `apps` folder puts it back at every boot.

## Build

```sh
./build.sh                                                   # macOS with Xcode (what GitHub Actions runs)
CC=xnu-clang SDK=$THEOS/sdks/iPhoneOS16.5.sdk ./build.sh     # a clang that targets iOS and links with ld64, an iPhoneOS SDK
```

The IPA is `build/Term.ipa`, signed ad hoc when `ldid` is on the PATH. GitHub Actions builds it on macOS on every push
(the IPA is the run's artifact); a tag `v<version>` publishes it on Releases as `Term-<version>.ipa`. The developer
builds it in WSL 1 (Debian) on Windows 10 with hakios-alioth's toolchain (`xnu-clang` after `source xnu-env.sh`) and
Theos' iPhoneOS 16.5 SDK.

## Licence

MIT (`LICENSE`). [libvterm](https://www.leonerd.org.uk/code/libvterm/) 0.3.3 by Paul Evans is MIT too, in `vterm/`
(`vterm/LICENSE`). The extra keys' layout and the colours follow [Termux](https://termux.dev).
