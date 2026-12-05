<!--
The Chinese release notes, kept beside CHANGELOG.md with the same shape: each release adds its section here too,
with the same version heading and date, a summary line, and ### 新功能 and ### 修复 for New and Fixed.
-->
# 更新日志

Kavoom 的每个版本，最新的在最上面。App 会显示你正在用的版本的发行说明。

## [Unreleased]

## [0.9.5] - 2026-12-05

来自对整个 App 的一次安全审查的修复。

### 修复

- AI 聊天：回复里只有 AI 拿到的地址（网页自己的图片和图片搜索的结果）会显示为图片。它写出的其他图片地址只显示为链接，不会载入，网页也就无法借回复把 AI 读到的内容发到别处。
- AI App：App 不能再用它按的键让 Kavoom 填入已存的密码，也读不到网页以明文显示的密码。显示着这样的密码时，Kavoom 不截图，也拒绝查看字段值的选择器。
- 扩展不能在本地文件上运行用户脚本，也不能在标签页中打开本地文件。
- 用“我的名片”填写会写明这张表单要从你的名片里取哪些信息（比如姓名、电子邮件和电话），并且只填这些。
- 提前载入网页只载入网页自己的链接，网页里来自其他网站的框架（比如广告）里的链接不会。
- 下载文件前先询问网站：网页在你没有点击时开始的下载也会被拦下。
- 下载规则：网页无法让另一个网站的 Cookie 被交给你的下载 App。
- OpenAI 兼容服务的密钥只发给你填写它时所用的服务器。改了服务器地址后，需要重新输入密钥。
- 只有网页本身可以请求使用 WebRTC，网页里来自其他网站的框架不行。
- 更新了广告拦截列表。

## [0.9.4] - 2026-12-05

第一个公开版本。下载 DMG，把 Kavoom 拖进“应用程序”，之后它会自己更新。

### 新功能

- 一个基于 macOS 自带 WebKit 的浏览器：没有 Chromium，没有 Electron，体积小，引擎的安全修复随 macOS 更新一起到来。
- 空间：每个空间有自己的颜色，也可以有自己的配置文件；固定的标签页、文件夹和收藏都在侧边栏里，后退、前进、重新载入和地址也在那里。
- 从 Arc、Chrome 及基于它的浏览器、Safari、Firefox 和 Orion 带来你的标签页、固定标签页、书签、历史记录和密码。
- 来自 Chrome 网上应用店的扩展、内置的广告和跟踪器拦截、自动处理 Cookie 弹窗，以及深色网页。
- 密码保存在你的钥匙串里，由 iCloud 钥匙串同步，用触控 ID 解锁。
- 把网站做成独立的 App、用 Kavoom Mini 打开来自其他 App 的链接，以及阅读器。
- 从 [Zigzag](https://github.com/ZigaoWang/zigzag) 的 8fe5839 分叉。
