发布新版本（供以后用）
======================

1. 改 Sources/main.swift 顶部 `let appVersion = "x.y"`，同步改 Resources/Info.plist
   的 CFBundleShortVersionString / CFBundleVersion，然后 `bash build.sh`。
2. 打包：hdiutil create ... 生成 `四级单词 vx.y.dmg`，用 FileBatchUpload 上传得到 CDN 链接。
3. 改本目录的 `latest.html`，把 `version` 和 `dmg`（CDN 链接）换成新的，notes 写更新说明。
4. 发布清单（在 latest.html 所在目录执行）：
   lark-cli apps +deploy --file-path ./latest.html --app-id app_17kzhm7n2pm
   用 `lark-cli apps +release-get --app-id app_17kzhm7n2pm --release-id <id>` 确认 status=finished。
5. App 启动时会读 https://4kqhmdv8xdwku.doubao.link/app/app_17kzhm7n2pm/
   （公开可访问），比对 version；比本地新就弹窗，点「立即更新」自动下载覆盖。
