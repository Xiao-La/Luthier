# Luthier

[English](README.md) · 中文

用来读外语原著的免费阅读器，支持 Mac、iPad 和 iPhone。读到不认识的词，点一下就能在旁边看到意思；顺手标一下掌握程度，下次它在书里再出现时，就会带着对应的颜色提醒你。

不需要注册账号，离线也能查词。

**[下载](https://github.com/Xiao-La/Luthier/releases/latest)** · [介绍](https://joyslog.top/luthier/) · [安装](#安装) · 需要 macOS 15、iOS 18 或 iPadOS 18 及以上系统

![《爱丽丝梦游仙境》的一页，点开了 curiosity 这个词](docs/zh.jpg)

## 功能

- **查词**：自带英语词典，有中英文释义，也会读取苹果系统里已有的词典。德、法、西、意、日、韩等语种可以在软件里免费下载离线词典，还能用维基词典或者自己添加的词典网站。
- **记词**：标记掌握程度，所有书通用。给 *peep* 标过一次，*peeped* 也会跟着算上。
- **看生词**：按出现次数查看一本书里还不认识的词，也可以连同原句导出到 Anki。读完一章，还能用书里的原句回想几个刚标的词。
- **阅读**：能打开没有 DRM 的 EPUB 和纯文本，有四种主题，支持朗读、句子翻译、划线、书签和全文搜索。
- **同步**：通过你自己的 iCloud 云盘同步书、阅读进度、词库和设置，不经过别人的服务器。

## 安装

### Mac

[下载](https://github.com/Xiao-La/Luthier/releases/latest) `.dmg` 文件，打开后把 Luthier 拖进“应用程序”。

软件没有经过苹果公证，第一次打开时会被 macOS 拦下来。关掉提示，到“系统设置”里的“隐私与安全性”最下面点一下“仍要打开”，以后就能正常使用了。

### iPhone 和 iPad

软件没有上架 App Store，需要用自己的 Apple ID 签名安装，有三种办法：

- **用 AltStore 或 SideStore**：把下面这个软件源加进去，就能在里面安装 Luthier，以后出了新版也在那里更新。

  ```
  https://raw.githubusercontent.com/Xiao-La/Luthier/main/altstore.json
  ```
- **用其他侧载工具**：[下载](https://github.com/Xiao-La/Luthier/releases/latest) `.ipa` 文件，签名安装。更新时直接覆盖安装，不要先删旧版，否则没同步的内容会丢。
- **用 Xcode**：打开 `iOS/Luthier.xcodeproj`，在 Signing & Capabilities 里选自己的 Apple ID，需要的话改一下 Bundle Identifier，然后运行到设备上。

免费 Apple ID 的签名七天到期，到期前要重新签一次。用 Xcode 安装的话，可以让 Mac 通过 Wi-Fi 自动续签，用法写在 [`Scripts/renew.sh`](Scripts/renew.sh) 开头。

## 隐私

没有账号，也不收集使用数据。只有在线查词、找图片、翻译句子和下载词典时才会联网，另外每天会向 GitHub 查一次有没有新版本，可以在设置里关掉。具体会连接哪些服务，写在[英文说明](README.md#data--privacy)里。

## 其他

自己编译的方法、代码结构和词典来源，见[英文说明](README.md#build)。

边读边标生词的思路，以及 Luthier 这个名字，都来自开源项目 [Lute](https://github.com/LuteOrg/lute-v3)，用过 Lute 的话，里面的书和单词可以直接导进来，也能把书的正文和单词导出回 Lute。

遇到问题或者有什么想法，欢迎[提 issue](https://github.com/Xiao-La/Luthier/issues)，用中文就行。代码采用 [MIT 协议](LICENSE)，词典各有自己的协议。
