# Ns--

自己写的 SwiftUI NodeSeek iOS 客户端（非官方，与 NodeSeek 官方无关）。
iOS 17+，仅 iPhone。纯客户端，无自有后端，数据直连 NodeSeek。

## 功能

- 首页：板块顶栏（可排序/隐藏）、左右滑切板块、按板块缓存、置顶轮播、
  新帖子/新评论排序、下拉刷新、长按预览帖子
- 帖子详情：原生渲染正文与评论、楼中楼一层展开、@用户与站内链接原生跳转、
  点赞/鸡腿/点踩/收藏、关注/屏蔽作者、图片全屏预览与保存、长图折叠、
  表格并排图、折叠块与 Callout、Tabs、代码块、打包 PDF
- 发帖/编辑/回复：Markdown 编辑器（编辑/预览、格式面板、表情）、
  多图上传（NodeImage 图床，最多 9 张）、发起投票、楼主一键抽奖
- 抽奖：帖子内抽奖卡片、开奖后中奖名单
- 搜索：搜索历史、热榜（实时/日/周）、结果按发布时间倒序
- 消息：回复我的/@我的/我的评论、私信聊天、未读角标、前台轮询刷新
- 我的：签到、鸡腿/星辰/主题帖/评论、今日进度、收藏、关注/粉丝、
  屏蔽名单、编辑资料、多账号切换、邀请码兑换、邮箱、图床授权
- 外观：顶/底栏液态玻璃（8 款样式，顶底独立）、滚动自动缩回、
  底栏按压透镜扫选、页面背景底色、主题色、字体与布局大小、
  日夜模式、长图展示方式等设置

说明：投票可在编辑器发起，帖子详情暂无原生投票卡片渲染；
部分入口（如抽奖主页、邀请兑换）为登录态内嵌网页完成。

## 安装

Release 附件 `Ns---1.0.ipa` 为未签名包，需自行签名后安装
（如 AltStore、SideStore、TrollStore 或自有证书）。
Bundle ID 为 `com.example.nodeseekswift`，覆盖安装保留登录状态与设置。

登录在 App 内通过 WKWebView 手动完成（含 Cloudflare 验证），
Cookie 存 Keychain；原生请求被 Cloudflare 拦时用隐藏 WKWebView
提取页面兜底。

## 构建

需要 Xcode 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)：

```sh
brew install xcodegen
xcodegen generate
open SeeklySwift.xcodeproj
```

HTML 解析用 [SwiftSoup](https://github.com/scinfu/SwiftSoup)。
代码分层：Views / ViewModels / Repositories / Parsing / Networking / Models，
UI 层不直接处理 HTML。

GitHub Actions 推送 `main` 自动构建未签名 IPA（产物在 `builds` 分支）。

## 致谢与许可证

- 数据层参考并改编自 [NS Connect](https://github.com/tyrad/nodeseek)（MIT）
- 部分功能参考 [iNod](https://github.com/chentyke/iNod)（MIT）
- 顶/底栏滚动收缩与液态玻璃逻辑移植自
  [zhihu-minus-minus](https://github.com/huamurui/zhihu-minus-minus)（GPL-3.0）

参考范围详见 [NOTICE.md](NOTICE.md)。本仓库以 GPL-3.0 发布，见 [LICENSE](LICENSE)。

## 免责

本项目为个人学习自用作品，非 NodeSeek 官方产品。
使用产生的账号、数据等风险自负；接口与页面结构变化可能导致功能失效。
