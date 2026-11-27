<p align="center"><img src="docs/icon.png" width="96" height="96" alt="文件关联助手图标"></p>

# 文件关联助手 · File Associations

一个原生 macOS 工具，用于集中查看和修改文件类型的默认打开应用。

## 功能

- **按后缀**查看默认应用，搜索常见格式，也可以手动添加后缀或从文件识别。
- **按应用**查看该应用默认打开的后缀和它也能打开的后缀，点击后缀直达设置。
- **访达右键**打开所选文件的关联设置。一级菜单由可选的访达扩展提供，覆盖个人主目录；也可通过「服务 → 设置默认打开应用」进入。
- 界面支持简体中文、English 和跟随系统。普通启动时详情区为空。

## 界面截图

![按后缀查看 PNG 文件的默认打开应用](docs/screenshot.png)

## 安装

从 [GitHub Releases](https://github.com/a24211317/mac-file-association-manager/releases/latest) 下载 ZIP，解压后将应用拖入「应用程序」。

## 构建和使用

需要 macOS 13 或更新版本，以及 Xcode Command Line Tools。构建产物同时支持 Apple 芯片和 Intel Mac，无第三方依赖。

```sh
./scripts/build.sh
```

解压 `build/FileAssociations-macOS.zip`，将「文件关联助手」拖入「应用程序」目录。此脚本为本地构建使用临时签名，生成的应用未经 Apple 公证。

要开启右键一级菜单，在助手中点击「设置 → 管理访达扩展…」，然后在系统设置中启用「文件关联助手」。右键单个带后缀的文件即可打开对应设置。选好应用后，点击「设为默认」提交，macOS 可能询问确认。共用同一文件类型的后缀会一起更改，例如 `.jpg` 和 `.jpeg`。

## 实现和隐私

主应用使用 SwiftUI、AppKit 和 Uniform Type Identifiers。关联查询和修改由系统的 `NSWorkspace` API 完成。访达扩展把文件后缀传给主应用以定位设置。应用在本机运行，无需账号，也不会上传文件或关联信息。

## English

File Associations is a native macOS utility for viewing and changing the default app for a file type. Browse by extension or app, add custom extensions, and switch between English, Simplified Chinese, and the system language.

Download the ZIP from [GitHub Releases](https://github.com/a24211317/mac-file-association-manager/releases/latest), or build on macOS with the Xcode Command Line Tools by running `./scripts/build.sh`. Unzip `build/FileAssociations-macOS.zip` and move the app to Applications. The universal app requires macOS 13 or later and is ad hoc signed for local use.

To use the top-level Finder command inside your home folder, open **Settings → Manage Finder Extension…** and enable File Associations. Right-click a single file and choose **Set Default Opening App**. The same command is available under **Services**. Choose a compatible app and click **Set as Default**. macOS applies the change to extensions that share the same file type.

## 许可证 · License

[MIT](LICENSE)
