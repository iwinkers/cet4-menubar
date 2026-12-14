# 四级单词 · 菜单栏版

一个常驻 macOS 菜单栏的四级单词小工具：菜单栏本身显示当天的 3 个单词，点一下弹出液态玻璃词卡，包含音标、中文释义、中英对照例句和常用短语。纯原生 Swift + AppKit，单文件工程，无第三方依赖。

![词卡预览](卡片预览.png)

## 特性

- **菜单栏显示**：菜单栏文字即当天单词，不用切窗口就能扫一眼。
- **液态玻璃词卡**：`NSGlassEffectView` 实现，强度可调（右键菜单内滑杆，0–100%）。
- **完整词卡**：单词、音标、释义、英文例句 + 中文翻译、常用短语、发音按钮（系统英文语音，离线可用）。
- **离线词库**：内置 2607 个四级单词，全部带音标、释义、中英对照例句，其中 2184 个带常用短语；按日期每天换词，一轮 2607 天不重复。
- **账号同步**：可登录每日英语学习网站，直接读取账号里排好的当天 3 个词（含例句、短语、顺序）。登录态保存在本机，每天静默同步一次。
- **深浅色适配**：图标与词卡随系统外观切换，走系统原生 `Assets.car` 双主题。
- **内置更新检查**：启动 8 秒后静默比对远端版本清单，有新版弹窗提示，一键下载、覆盖安装并自动重启；右键菜单也可手动「检查更新…」。

![图标](图标预览.png)

## 安装

1. 下载 Releases 里的 `四级单词 vX.Y.dmg`。
2. 打开 DMG，把「四级单词」拖进「应用程序」。
3. 首次打开若提示「无法验证开发者」，到「系统设置 → 隐私与安全性」点「仍要打开」。

> 应用未做 Apple 公证签名，首次启动被 Gatekeeper 拦一次属正常现象。

## 使用

| 操作 | 说明 |
| --- | --- |
| 左键点菜单栏图标 | 弹出/收起词卡 |
| 词卡上的 🔊 | 朗读当前单词 |
| 右键菜单栏图标 | 播放发音、下一个单词、在网站中打开、检查更新、液态玻璃强度、还原默认强度、重新同步账号、切回离线词库、开机自动启动、退出 |

快捷键：`⌘P` 播放发音，`⌘N` 下一个单词，`⌘O` 在网站中打开，`⌘S` 重新同步账号，`⌘Q` 退出。

## 从源码构建

只有 `swiftc` 就够，不需要 Xcode：

```bash
bash build.sh
```

`build.sh` 会编译 `Sources/main.swift`、拷贝 `Resources/`、生成 `build/四级单词.app`。脚本里固定了 `DEVELOPER_DIR=/Library/Developer/CommandLineTools`，所以只装 Command Line Tools 的机器也能编。

打 DMG：

```bash
mkdir -p /tmp/dmgstage
cp -R build/四级单词.app /tmp/dmgstage/
cp 使用说明.txt /tmp/dmgstage/
hdiutil create -quiet -volname "四级单词 vX.Y" -srcfolder /tmp/dmgstage -ov -format UDZO "四级单词 vX.Y.dmg"
```

## 目录结构

```
Sources/main.swift        全部代码（单文件，约 1300 行）
Resources/Info.plist      版本号、bundle id、登录项配置
Resources/words.json      离线词库（2607 词）
Resources/Assets.car      深浅色双主题图标
Resources/*.icns          备用 icns 图标
icon.xcassets/            图标源文件（浅色 / 深色 / 着色）
build.sh                  构建脚本
使用说明.txt              随 DMG 分发的用户手册
publish_release.md        发版流程（版本清单怎么更新）
latest.html               远端版本清单的源文件
```

## 更新机制

远端版本清单是一个公开的静态 HTML 页面，里面 `<pre id="release">` 包一段 JSON：

```json
{ "version": "2.8", "dmg": "https://...dmg", "notes": "本次更新内容", "releasedAt": "2026-12-15" }
```

App 启动后拉取该页面，用正则取字段，按点分段比较版本号（`2.10 > 2.9` 也判对）。发现更新后：弹窗 → 用户点「立即更新」→ 下载 DMG 到临时目录 → 挂载 → 校验包内版本 → 脚本等旧进程退出后替换 `/Applications/四级单词.app` → 自动重启。选「稍后」会记下该版本，不再重复提示。

清单地址写在 `Sources/main.swift` 的 `releasePageURLString`，换成你自己的页面即可。

## 数据来源

`Resources/words.json` 由公开的四级词表整理，例句与短语为人工/脚本补全。词库如需替换，保持字段结构一致即可。

## 许可证

MIT