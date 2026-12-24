# NOTICE

本项目的数据层（`SeeklySwift/Networking/`、`SeeklySwift/Parsing/`、
`SeeklySwift/Repositories/`、`SeeklySwift/Models/`）在修正推测实现时，
参考并改编了开源项目 **NS Connect**（https://github.com/tyrad/nodeseek，
main 8ac7db7，MIT 许可证）的以下部分：

- 登录/Cookie：登录页路径 `/signIn.html`；Cookie 按「账号会话 / Cloudflare
  过盾 / 站点偏好」排除法分类，切号与同步时保留过盾 Cookie
  （参考 `NodeSeekCookieClassifier`、`CookieBridge`）。
- 请求指纹：按系统版本/设备动态拼 Safari User-Agent、Accept /
  Accept-Language 请求头（参考 `WebRequestFingerprint`）。
- 帖子列表与详情解析：列表项/标题/作者/头像/板块/浏览/回复/置顶/锁定
  选择器，详情主楼与评论容器、`data-comment-id`、分页，
  以及页面配置 `script#temp-script`（base64 JSON）中
  `user` / `postData`（op、postPageCount、comments 的反应计数等）字段
  （参考 `XPathRules`、`KannaNodeSeekParser`，改编为 SwiftSoup 选择器）。
- 头像：`/avatar/{uid}.png` 构造规则与页面真实 src 兜底、图片请求头。
- 发帖/编辑/反应/签到/关注等接口路径与请求体，`csrf-token` 随机 16 位
  请求头，以及投票接口 `x-dynamic-sign` 的 SHA-1 签名算法
  （参考其各 Client 与 AutomationScripts）。
- 通知/私信/用户主页/收藏/评论/讨论列表接口与字段，
  热榜第三方 JSON 数据源（参考其 Notification / DirectMessages /
  UserContent / HotList 实现）。
- 楼中楼回复关系：从原始 Markdown 前导引用/@回复前缀提取目标楼层
  （参考 `CommentReplyRelationParser` 的判定规则，简化实现）。

本项目的 UI、整体架构与代码组织为自有实现，未引入 NS Connect 的
UI 代码或资源。直接改编的代码段已在对应文件头注释中标注来源。

顶栏/底栏随滚动收缩的逻辑移植自开源项目
**zhihu-minus-minus**（https://github.com/huamurui/zhihu-minus-minus，
GPL-3.0）：`src/hooks/useCollapsibleChromeScroll.ts` 的滚动增量累积
（顶/底各自独立 offset、各自钳制到 hideDistance、lastScrollY 始终
更新、回顶部清零）与 `src/app/(tabs)/index.tsx` 中顶栏
translateY=-topOffset、opacity=1-topOffset/hideDistance 的应用方式，
适配为 SwiftUI 的 `ScrollChromeController`（底栏改为以 bottomOffset
驱动缩成小胶囊）。该部分代码遵循 GPL-3.0，本仓库整体以 GPL-3.0 发布（见 LICENSE）。

顶栏/底栏液态玻璃材质同样移植自 zhihu-minus-minus（GPL-3.0）：
`src/components/surfaces/FloatingSurface.tsx` 的可用性判定
（iOS 26 玻璃 API 存在且未开「减少透明度」才用系统 regular
Liquid Glass、无 tint、非交互；否则 BlurView 回退）、
`src/components/home/GlassTopNavigation.tsx` 的顶栏胶囊
（玻璃层绝对填充垫在内容下、强制浅/深色、圆角为高度一半、
hairline 边框 contentBorder、无阴影无填充，玻璃模式只靠位移
隐藏不用透明度）与 `src/app/(tabs)/_layout.ios.tsx` 原生底栏
的系统 regular 玻璃材质及 `src/app/(tabs)/index.tsx` 自定义
底栏回退参数（BlurView intensity 130、浅色
rgba(255,255,255,0.85)/深色 rgba(0,0,0,0.7)、圆角 32/高 64、
选中指示 primary_26），适配为 SwiftUI 的 chromeGlassCapsule
（`SeeklySwift/Views/ChromeViews.swift`）。

登录判定移植自 NS Connect 的 AddAccountWebViewController：
隔离 nonPersistent 数据存储、只注入 Cloudflare Cookie、每秒轮询
带 window.__config__ 抓取的页面 HTML 并解析账号。
默认头像为 SVG 套 .png 后缀，检测方式参考其 SVGContentInspector，
渲染后以 PNG 缓存到手机。

1.0.6 参考对照（功能实现以开源项目为准，未自创接口/参数）：
- 阅读等级 rank 语义（0 公开 / 1–6 等级 / 255 私有）与发帖/编辑请求体：
  NS Connect `DiscussionReadRank`、`NewDiscussionDraft`、
  `EditableDiscussion`（edit-discussion 不提交 category 的说明亦出自
  iNod 接口记录；本项目按用户要求带上 category，服务端不认则忽略）。
- 板块清单（含贴图 photo-share、内版 inside 及内版 5 鸡腿、改私有
  10 鸡腿）：NS Connect `NewDiscussionSettings`。
- 编辑资料 Bio/签名/Readme：NS Connect `NodeSeekProfileEditClient`
  （POST /api/account/introduction，getInfo?readme=1&signature=1 回填）。
- 头像上传：NS Connect `ProfileAvatarUploader`
  （POST /api/avatar/upload，multipart token/name/img，
  x-csrf-challenge: simple-token）。
- 鸡腿流水：NS Connect `UserCreditRecord` / loadCredits
  （GET /api/account/credit/page-N，行 = [变动,余额,理由,时间]）；
  星辰记录：其 loadStardust（GET /api/stardust/list，cursor 分页）；
  主题帖/评论：其 UserContent 列表接口
  （list-discussions / list-comments，rank 为阅读等级）。
- 详情等级徽章选择器：NS Connect `XPathRules.contentAuthorBadges`
  （.author-info .nsk-badge/.role-tag）；等级按鸡腿数
  100×等级²、最高 6 级的算法出自 iNod（chentyke/iNod）docs/API.md
  接口记录，该文档亦记录了上述官网接口格式。

## 1.0.7 参考对照

- 当前用户：NS Connect `NodeSeekService.loadAccount` +
  `KannaNodeSeekParser.parseAccount`（用户卡片 / temp-script /
  captured-config 三处合并，名字兜底顺序）与
  `NodeSeekUserContentClient.loadProfile`（getInfo detail 字段：
  member_id/member_name/rank/coin/stardust/nPost/nComment/follows/fans/
  bio/readme/created_at）。首页解析只取 uid，资料以 getInfo 为准。
- 详情等级：徽章选择器同 1.0.6 的 `contentAuthorBadges`；徽章/配置
  缺失时按 uid 用 getInfo 的 detail.rank 补齐。
- 用户主页帖子计数：NS Connect `DiscussionItem` 只有 rank/title/post_id，
  list-discussions 不返回浏览/评论数，界面隐藏计数不显示假 0。


NS Connect 采用 MIT 许可证，全文如下：

```
MIT License

Copyright (c) 2026 NodeSeek iOS contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 1.0.8 参考记录

- 详情作者等级：对照 NS Connect `NodeSeekAuthorRankClient`——裸 GET
  `/api/account/getInfo/{uid}`、Referer 为帖子页、取 `detail.rank`。
  详情 HTML 与 __config__ 的 poster 均无等级字段，只能逐 uid 取。
- 置顶轮播样式照用户提供的 Seekly 录屏（整行样式+行下圆点），
  列表紧凑度、点头像/用户名进主页、用户名深黑为用户要求。

## 1.0.9 参考记录

- @提及：HTML 里 @用户名 是指向 /space/{uid} 的链接（与 NS Connect
  解析作者主页链接同一规律），提取 name→uid 标主题色点进主页；
  纯文本 @ 按用户名抓 /space/{name} 解析 member_id，解析不到不跳。
- 置顶轮播数据：rotateTopics 在首页全部配置根（temp-script +
  captured-config）中递归查找，旧实现只查一份导致漏抓只剩一条。
- 回复栏展开图标、主页评论行高/用户名/返回箭头为用户要求。

## 1.1.0 参考记录

- 编辑资料签名回填：NS Connect `NodeSeekProfileEditClient` 的
  `IntroductionResponse.Detail` CodingKeys 为
  `signatureMarkdown = "signature_markdown"`；旧代码读驼峰名导致
  签名回填为空，现按 `signature_markdown` 读取。
- 特殊标签：NS Connect `NodeSeekUserContentClient.loadProfile`
  解析 getInfo `detail.roles[].display_text`（交易中介/管理/服主等）；
  详情徽章选择器 `.author-info .nsk-badge/.role-tag` 中非楼主/非 Lv
  的文字一并作为特殊标签，两处合并去重。
- 加入天数与等级同一次裸 getInfo 取齐（`detail.created_at` +
  `detail.rank`，对照 `NodeSeekAuthorRankClient`），按 uid 缓存，
  不每楼多发请求。
- @提及导航上提到详情根视图统一注册，正文去掉 textSelection
  （会吞链接点击）；别人主页版式照用户提供的 Seekly 截图。

## 1.1.1 参考记录

- 别人主页资料：对照 NS Connect `NodeSeekUserContentClient.loadProfile`
  只带 `?readme=1`（Referer `/space/{uid}`）；`signature=1` 只在
  `NodeSeekProfileEditClient` 自己编辑资料时带。上一版看别人主页也带
  `signature=1`，资料全空只剩占位名与假 Lv0。现按参考实现分开，
  等级拿不到不兜底显示。
- @提及/签名链接：解析层保留内联链接 href（转 Markdown），渲染层
  统一拦截站内 `/space/`、`/post-` 链接，目的地 cover 呈现，
  不再与行内 navigationDestination 注册冲突。

## 1.1.2 参考记录

- 楼中楼关系：对照 NS Connect `CommentReplyRelationParser.extractTargets`
  与 `ThreadedReplyIndex`——从原始 Markdown 前导引用块头
  `> @用户名 [#楼](/post-{id}-{页}#楼) 发布于…` 和前导段落
  `@用户名 [#楼](…)` 提取同帖直接回复目标（楼层小于本楼、去重），
  第一个目标为父楼；嵌套显示时剥离重复父引用（对照其
  `displayMarkdown`）。本项目把子楼内嵌在父楼下（照用户提供的
  Seekly 视频版式），NS Connect 本身是面板式展示，版式未照搬。
- @提及点击改为正常导航推入对方主页（照 Seekly 视频），
  不再 fullScreenCover。
- 顶栏/底栏液态玻璃：iOS 26+ 系统 UIGlassEffect，低版本
  ultraThinMaterial 回退，高光描边与柔和阴影为自有实现。

## 1.1.3 参考记录

- @/站内链接拦截：对照 NS Connect `DetailRichTextView`（DTCoreText +
  链接覆盖按钮 + `linkTapHandler` 委托回调，从不让系统打开链接）与
  `AppDeepLink` 路由、jump-link 策略文档。本项目富文本改
  UITextView 委托拦截每一次链接点击：`/space/` 进主页、`/post-`
  进帖子、`/jump?to=` 解析目标开浏览器、其余站内路径进已登录
  内嵌 WebView，只有真外链交系统浏览器。SwiftUI Text + openURL
  环境在真机上没拦住 @，已弃用。
- 顶栏/底栏玻璃：UIGlassEffect 改 clear 样式、无 tint，去掉白色
  高光渐变填充与回退白色底衬，只留描边与阴影，栏下内容透出。
- 1.1.4 对照 NS Connect（tyrad/nodeseek，MIT）：表情图判定
  StickerImageRules（/static/image/sticker/、/sticker/）+
  DetailImageLayout.fixedStickerHeight=65、普通图不放大
  （scaledSize scale=min(1,…)）；@用户链接一律原生主页
  （AppDeepLink user 路由），按名直推、主页内解析 uid；
  楼中楼关系补认渲染形态引用头。玻璃改 regular 样式无白层。

## 1.1.6 参考记录

- 按名进主页：@链接形态为 `/member?t={name}`（NS Connect 详情样本），
  站点重定向 `/space/{uid}`；解析先看重定向最终 URL，再从页面
  配置/canonical/用户名链接/原始 JSON 多路提取 member_id，
  中文名严格百分号编码。
- 邀请好友：原站 1000 鸡腿或 200 星辰兑换邀请码（/invite），
  邀请码只显示一次、无可读历史；原生页显示价格与余额、确认后
  打开原站兑换页（参考 Nodyssey InviteScreen 的功能划分，
  未复制其代码）。
- NodeImage 授权弹窗：对照 NS Connect
  `NodeImageAuthViewController` 的 WKUIDelegate
  `createWebViewWith` + `javaScriptCanOpenWindowsAutomatically`，
  授权新窗口在同一视图打开、回跳后关弹窗提取 Key。
- NS Connect 部分遵循 MIT License，Copyright (c) 2026
  NodeSeek iOS contributors，署名见本文件开头。

## 1.1.7 参考记录

- NodeImage 授权后自动添加 Key：照 NS Connect
  `NodeImageAuthViewController` 移植 bridge 脚本（页面 postMessage
  转发、焦点/可见触发重提取）、startAuthorization（点 startAuthBtn，
  找不到走 /connect?target=NodeImage）、extractAPIKey（登录后只点
  一次 apiBtn 填充 apiKeyInput、250ms 轮询读框、同源
  /api/user/status 兜底）和 1/2.5/5/8 秒跟进提取；
  `NodeImageAuthorizationMessage` 递归找 api_key、
  `NodeImageAPIKeyNormalizer` 剥头行/Bearer/引号等价移植。
  旧版从不点 apiBtn 且请求跨域 /api/user/api-key，提取不到 Key。
- NS Connect 部分遵循 MIT License，署名见本文件开头。

## 1.1.8 参考记录

- 楼中楼：整合 sry 提供的 nodeseek-nested-reply-fix.zip 补丁
  （基于本仓库代码的修改，无第三方来源标注）。统一 replyHead
  回复头识别（原始/渲染形态，链接须指向本帖且锚点一致），
  块兜底连续收集多个回复目标；建树嵌套封顶 3 层、更深回复
  平铺在最后一层一条不丢；嵌套层只剥指向父楼的引用块/前缀，
  引用别处内容保留；「回复 @对方」优先显示实际回复对象。

## 1.1.9 记录

- 楼中楼改为只套一层（sry 要求）：根楼下全部后代回复按楼层号
  平铺在同一层（同一缩进+竖线），不再逐层嵌套；每个根楼线程
  只有一个展开/收起，子楼不再有各自的展开/收起。关系解析、
  剥前缀（只剥指向实际父楼的引用块/前缀）、「回复 @对方」显示
  实际回复对象、自动展开设置、连续滚动/翻页关系保持 1.1.8。

## 1.1.10 记录

- 置顶横幅：整合 sry 提供的 pinned-banner.zip 补丁
  （pinned-banner.patch + 完整 HomeViews.swift，基于本仓库
  1.1.9 代码的修改，无第三方来源/许可证标注）。置顶区由与
  列表一致的整行轮播改为圆角色块横幅卡片：两侧露出相邻
  卡片边缘，置顶帖重复 200 份从正中开始、首尾无缝循环，
  约 4 秒自动滑下一张、手动左右滑后重新计时，指示点改为
  当前拉长的胶囊；卡片显示「置顶」+标题、作者/时间/分类
  与评论数，点卡片进帖子详情。横幅数据（rotateTopics +
  置顶帖去重）不变。

## 1.1.11 记录

- 抽奖卡片：整合 sry 提供的 lottery-card.zip 补丁
  （lottery-card.patch + 新增 LotteryViews.swift + 完整
  DetailViews.swift；完整文件基于 1.1.8，只取补丁的抽奖
  部分，未回滚 1.1.9 楼中楼只套一层；无第三方来源/
  许可证标注）。主楼带本帖开奖链接
  `/lucky?post={id}&time=…&count=…` 时，正文下方显示
  原生抽奖卡片：礼物图标 + 奖品（从正文「奖品：xxx x2」
  行提取，无则用标题）+ 数量 + 开奖时间；「查看开奖」
  打开登录态原站开奖页。只认本帖链接，引用别人抽奖帖
  不显示。「我的」八宫格抽奖入口（/lucky）不变。

## 1.1.12 记录

- 抽奖卡片开奖后显示中奖用户和「已开奖」徽标（sry 要求）。
  中奖数据来源：原站开奖页 `/lucky?post=…&mode=view` 是 JS
  渲染页（URLSession 只拿到 Loading 空壳），结果区为
  `.rank-row`（序号/头像/用户名链接 /space/{uid}/楼层，
  含（重复）/（不符合条件）标注）；类名对照 SeekFlow
  （TipsY14/SeekFlow，Apache-2.0）对原站 lucky 页的样式
  选择器与真实开奖帖页面文本核对，未抄其代码。NS Connect
  只有 /lucky 入口、Nodyssey 只生成开奖链接，均无现成
  中奖接口，不 invent 接口。实现：登录态隐藏 WKWebView
  等结果区渲染后解析（与现有数据层一致，UI 不碰 HTML），
  中奖用户头像+用户名点进软件内部主页，全部列出含标注；
  未开奖保持原卡片，名单抓不到显示加载/重试不显示假名单。
- 横幅滑动修复（sry 真机报告 1.1.11 横幅不自动滑、手动
  也滑不动）。排查：整合代码与 pinned-banner.zip 完整
  文件一致无漏接线，无手势拦截层；根因判定为 LazyHStack
  重复 200 份 + scrollPosition 跳正中——正中格子未物化，
  绑定位置与实际偏移对不上，自动推进落不到真实偏移、
  手动拖被吸回。改非懒加载 HStack 有限份数（总格数
  封顶约 90、奇数份从正中开始）、卡宽视口-64 两侧各
  露 24、滑近边缘停稳后无动画回中等价格、出现/数据
  变化时重置自动计时。手势只能真机复测。

## 1.1.13 记录

- 下拉刷新修复 + 两个刷新按钮（sry 要求，附截图）。
  首页下拉刷新：refreshable 改直接挂滚动容器、加
  scrollBounceBehavior(.always) 强制回弹，刷新走统一
  vm.refresh()（回到第一页重新请求，列表与横幅一起
  更新、防连点、失败保留旧列表）；详情/消息/个人页
  各列表下拉刷新一并加强制回弹。
- 首页右下悬浮区排序按钮上方加同风格圆形刷新按钮：
  点按回顶部并刷新当前分类（含横幅），刷新中图标
  转动并禁用防连点；排序按钮行为不变。
- 帖子详情回复列表最下方加截图同款浅灰胶囊
  「刷新最新回复」：连续滚动拉最后一页拿新总页数、
  补齐中间页合并新回复，翻页模式刷新当前页更新
  总页数；不跳回顶部、不清已加载评论，楼中楼展开
  状态保留。刷新中显示转圈并禁用。

## 1.1.14 记录

- 帖子列表点头像/名字不进主页修复（sry 真机报告）。
  根因：整行外层 Button 套内层头像/用户名 Button，真机
  内层点击被外层吞；且每行各自注册 isPresented 目的地
  再叠根部 item 目的地，同栈几十份注册推送不可靠；uid
  缺失时头像/名字直接不可点。改：行点击改 onTapGesture
  （内层按钮优先），导航收归列表根单一
  navigationDestination(item:)（PostListTarget：帖子/
  用户二选一），首页/搜索（含热榜）/历史/收藏/我的
  主题帖与评论/别人主页主题帖/消息列表统一回调；
  uid 缺失从头像 URL 提取、再缺按用户名进主页解析。
- 开奖名单加载失败修复（sry 真机报告，1.1.12/1.1.13
  隐藏 WKWebView 抓 .rank-row 链真机不通）。查证原站
  真实数据链：/lucky 页 JS 调
  GET /api/content/floor-data?postId={id}&time={毫秒}
  拿参与楼层，drand 公开随机数（chain
  8990e7a9…b2ce、round=(time-1595431050000)/30000）
  经 cyrb128 + sfc32 排序，按 start 起始楼层与
  duplicate 去重规则取前 count 名。接口与算法对照
  iNod（chentyke/iNod，MIT）LuckyDraw 与
  SiteDataStore+LuckyDraw 及其 docs/API.md 改编
  （保留 MIT 出处），与官网同一结果；drand 请求不带
  NodeSeek Cookie。网页 .rank-row 解析保留为兜底并
  放宽（无链接退回 .member-name 文本、标注/楼层多
  形态）。失败分类（未登录/Cloudflare/超时/结构/
  网络）UI 显示简短原因+重试，重试真重抓；不显示
  假名单。沙箱被 Cloudflare 挡，floor-data 真实响应
  未能在沙箱验证，算法已与 JS 原版 cyrb128/sfc32
  双实现对照一致，真机复测为准。

## 1.1.15 记录

- 置顶横幅换 sry 提供的横幅代码
  （nodeseek-swiftui-pinned-carousel.zip，2026-12-12）。
  zip 为本仓库 1.1.14 完整快照（19 文件，LICENSE/
  NOTICE 与当前版一致、无第三方来源/许可证标注），
  仅 HomeViews.swift 不同，整文件套用，未回滚
  1.1.14 列表点头像/名字进主页与开奖名单数据链、
  1.1.13 下拉刷新与刷新按钮等后续改动。
- 新横幅为信息流样式置顶轮播（PinnedPostCarousel）：
  头像、标题、橙色置顶书签、作者/时间/分类、
  浏览/评论数，与列表排版一致，取代 1.1.10 的
  圆角色块卡片横幅（两侧露边、胶囊指示点）。
  TabView 分页 + 3 份槽位复制、停中间一份，
  滑入首尾副本后无动画回中，首尾无缝循环；
  约 4 秒自动轮播（手动滑动/拖动圆点/滚离顶部/
  切后台暂停或重置计时）；圆点指示器可点可左右
  拖动切换（带触感反馈）。点头像/用户名进软件
  内部主页，点行其他处进帖子详情；数据仍为
  rotateTopics+置顶帖去重。针对 1.1.11 真机
  「横幅不自动滑、手动也滑不动」：不再用
  ScrollView+scrollPosition 定位，改系统分页
  TabView 驱动滑动。手势与自动轮播只能真机复测。

## 1.1.16 记录

- 帖子列表点头像/名字只进帖子（sry 2026-12-12 更正，
  推翻 1.1.14 列表头像/名字进主页）：首页/搜索/历史/
  收藏/我的主题帖与评论/别人主页主题帖等所有帖子行，
  头像和用户名区域与点行其他处一样只进帖子详情，
  不再进个人主页；置顶轮播行同样整行进详情。
  个人主页入口只保留帖子内部（详情楼主/回复/楼中楼
  头像用户名、@用户、中奖用户）；消息/关注/粉丝/
  屏蔽等用户列表入口不变。1.1.14 列表根单一导航
  结构保留，只去掉帖子行内层头像/用户名按钮。
  1.1.15 已 push 构建，本项顺延 1.1.16 一并交付，
  横幅代码同 1.1.15 记录。

## 1.1.17 记录

- 帖子列表样式按 sry 2026-12-12 发的代码
  （nodeseek-swiftui-pinned-carousel-ca6609e9.zip，
  基于 1.1.14 完整快照、无第三方来源/许可证标注）
  改：首页帖子行去掉浅灰圆角卡片块，改白底平铺 +
  左缩进 16 分割线，置顶轮播下分割线同样左缩进；
  同步到历史/搜索结果/别人主页主题帖（收藏/我的
  主题帖原本已是平铺分割线）。zip 里旧版列表头像/
  名字进主页接线不套（1.1.16 更正保留：列表点头像/
  名字只进帖子），顶栏和底栏不变，横幅轮播保持
  1.1.16。
- 「紧凑布局」开关改「布局大小」滑杆（sry 要求可
  自由调节）：连续调节 80%–125%，联动帖子行与
  置顶行的头像、标题/元信息字号（幅度减半）、
  行内间距与上下留白，设置页带实时预览和百分比、
  可一键回默认 100%，持久保存。旧紧凑开关值迁移：
  开=86%（约旧紧凑档）、关/未设置=100%，只迁移
  一次。数值钳制在范围内，极端值不挤坏布局。

## 1.1.18 记录

- 帖子详情主楼点赞/鸡腿/点踩/收藏做实功能 + 确认弹窗 +
  数量显示（sry 2026-12-12 要求）。接口对照 NS Connect
  （tyrad/nodeseek，MIT）Post/Comment*AutomationScript 与
  NodeSeekCommentSubmitter：点赞 POST /api/statistics/upvote、
  鸡腿 POST /api/statistics/like、点踩 POST
  /api/statistics/dislike，均 {commentId, action:"add"}
  （主楼传主楼 commentId），只有 add、不可取消，已操作
  服务端拒绝；收藏 POST /api/statistics/collection
  {postId, action:"add"/"remove"} 可切换。数量来源：
  __config__ comments[].upvoteCount/likeCount/dislikeCount
  与 postData.collectionCount（缺失退渲染菜单数字），
  已操作状态看 upvoted 与菜单 .menu-item.clicked
  （对照其 KannaNodeSeekParser parseReactionClicked）；
  成功后数量以响应 current / postCollectionCount 为准，
  没带时 +1/-1。点击任一动作先弹确认弹窗，确认才请求，
  取消不发；已点赞/投鸡腿/点踩再点只告知不能取消；
  未登录先打开登录页。回复/楼中楼点赞/鸡腿/点踩同弹窗、
  数量常显（含 0），评论无收藏。沙箱被 Cloudflare 挡，
  真实请求未在沙箱验证，以真机为准。

## 1.1.19 记录

- 按 sry 2026-12-12 发的修改说明文档（Nodeseek_Swiftui.md，
  基于较早主干、无第三方来源/许可证标注）改两部分。
  第一部分新增：帖子详情魔法标签页 nsk-magic-tabs
  （Models 新增 ContentTab 与 ContentBlock.Kind 的
  .ansiCode/.tabs，Parsing 认容器逐页解析、页内块走同一
  blocks(from:)，CommonViews 新增 MagicTabsView 胶囊标签
  切换、页内图片/@/内链同正文）+ ANSI 彩色终端渲染
  （pre 认 language-ansi/data-ansicode，span
  data-ansicode="27" 还原为 ESC，ANSITerminalView 暗色
  终端框 + 适应/放大切换，ANSIParser 转
  AttributedString）；图片兜底去重递归进标签页，标签内
  测速图不在正文底部重复。适配差异：文档的 parseBlocks
  在当前版是 blocks(from:)；文档 clone span 改文本的
  copy()/wholeText() SwiftSoup 不确定，改逐节点遍历还原
  原始文本（保留空白对齐、不改原 DOM），普通 code 块
  同样保留原始空白。
- 第二部分（首页置顶轮播 + 扁平帖子列表）逐项对照：
  当前版 1.1.16 信息流轮播（TabView 分页/3 份槽位/
  4 秒自动/圆点可点可拖/无缝回中）与 1.1.17 白底平铺
  + 左缩进 16 分割线已与文档等价，未整文件覆盖、无
  新增改动。文档 settings.compact 处当前版已是布局
  大小滑杆联动（行高/头像/间距），不加回紧凑开关；
  文档轮播/列表 onAuthorTap 进主页不套，保留 1.1.16
  更正（列表点头像/名字只进帖子，主页只从帖子内部进）。
- 沙箱被 Cloudflare 挡，post-1125135-1 真实页面未在
  沙箱验证；解析逻辑用构造 HTML 片段等价自测（标签
  配对/ESC 还原/strip 无裸码/图片去重），以真机为准。

## 1.1.20 记录

- 按 sry 2026-12-12 发的修改说明
  （Nodeseek_Swiftui-03ea314f.md，基于当前主干、无第三方
  来源/许可证标注）改点赞/鸡腿/点踩：Models 新增
  ReactionKind（接口路径/确认标题与文案/成功 toast 按
  文档），CommentItem/PostDetail 状态字段对齐文档命名
  upvoted/chickened/disliked（原 liked/chickenGiven 改名）；
  Parsing 修主楼 cfg 三路匹配（data-comment-id → 锚点
  楼层 → 推算楼层，commentID 从 cfg 补，修主楼计数
  偶发为 0），计数读 upvoteCount/likeCount/dislikeCount
  含别名字段、cfg 缺失时 DOM 操作栏兜底读数，状态读
  upvoted/liked/disliked（缺失退菜单 clicked）；
  Repositories 新增强类型 reactComment/reactPost，参数
  commentId + action add/remove，三动作可取消切换
  （推翻 1.1.18 的只有 add 与「不能取消」文案）；
  DetailViews 主楼与评论行换 ReactionBar（二次确认
  「确认点赞/确认赠送 1 个鸡腿/点踩」、取消时「确认
  取消…」、成功 toast 按文档、已操作高亮、提交中转圈
  防连点、数量常显含 0 不加千分位）。
- 与文档的适配差异：文档 ReactionBar 计数 >0 才显示，
  按既有要求改为常显含 0；文档收藏按钮无数量无确认，
  保持 1.1.18 收藏真实功能 + 确认弹窗 + 数量 + 可切换
  （点按走外层收藏确认）；未登录点按先走登录页；
  成功后回调视图模型同步计数/状态（换页/刷新不回退），
  数量以服务端 current 为准、没带时 +1/-1；文档
  reactComment/reactPost 返回 Void，当前版返回服务端
  最新数量 Int?；cfg 有但计数段缺失时保留原菜单数字
  兜底。接口字段依据文档与 NS Connect（MIT）对照。
- 沙箱被 Cloudflare 挡，真实请求未在沙箱验证，以真机
  为准。

## 1.1.21 记录

- 按 sry 2026-12-12 发的 SVG 徽章修复说明
  （Nodeseek_Swiftui_Svg.md，基于当前主干、无第三方
  来源/许可证标注）修正文 SVG 徽章拉伸变形：根因
  ImageLoader.decode 把所有 SVG 交给正方形头像渲染器
  （画布/img 写死 512x512），120x20 徽章被拉成整屏宽
  正方形。decode 加 forceSquare 参数（头像 true、正文
  false），SVGAvatarRenderer 先解析 width/height/viewBox、
  没有则 JS 读 naturalWidth/Height，按真实宽高比截图，
  Retina 倍率渲染；RemoteImageView 改 scaledToFit，
  只声明高度时等比算宽，小高度徽章圆角收敛
  min(4,h/5) 不裁成胶囊。磁盘缓存存原始字节，改完
  自动生效无需清缓存；头像正方形、贴纸固定高 65pt、
  正文大图整宽不变。
- 与文档的适配差异：viewBox 只取属性值本身解析
  （文档版从整标签抽数字，xmlns 等属性数字会混入导致
  只有 viewBox 时解析失败）；width/height 属性正则加
  负向后顾避免 stroke-width 误匹配；头像正方形边长
  保持原下限 256（文档 128，头像调用 maxPixel 本就
  >=256，行为等价）。
- 沙箱验证不了真机渲染；尺寸解析用构造 SVG 片段
  自测（width/height、仅 viewBox 带 xmlns、单边+viewBox、
  无尺寸、stroke-width 干扰），以真机为准。

## 1.1.22 记录

- 按 sry 2026-12-12 发的修复说明
  （Nodeseek_Swiftui-84c5b9f0.md，基于当前主干、无第三方
  来源/许可证标注）修帖子点赞/鸡腿/点踩计数全为 0 与
  首页置顶横幅消失。根因一：configRoots 对 script 标签
  用 el.text()，SwiftSoup script 内容是 DataNode，.text()
  恒空，temp-script/captured-config 的 base64/JSON 永远
  读不到；新增 scriptBody 优先 el.data()、空时退回 text，
  两处配置读取都改走它。根因二：parseRotateTopics 字段
  映射与站点真实 JSON 不一致，补 titleText、嵌套
  op{uid,name,avatar}、categoryWord、lastCommentDateRel、
  locked，跳过 blocked，rank 0 归一为 nil。
- 同类排查：全仓对 script 标签取内容的只有 configRoots
  两处（temp-script 与 nodeseek-captured-config），已一并
  改 .data()；登录账号、用户资料、等级、收藏数、详情
  计数/状态、rotateTopics、@按名解析 uid 等 config
  消费路径全部经 configRoots/configRoot，无其他
  script .text() 读取点。Networking/ProfileViews 里是
  JS 注入 captured-config 脚本，非读取。DOM 兜底保留。
- 沙箱被 Cloudflare 挡，真实页面未在沙箱验证；用构造的
  temp-script base64 JSON 片段自测解码与
  rotateTopics/计数/状态字段，以真机为准。

## 1.1.23 记录

- 按 sry 2026-12-12 发的全量审计与修复文档
  （Nodeseek_Swiftui-fc031019.md，审计基准 0279393
  v1.1.22、无第三方来源/许可证标注）实施三部分。
- 第一部分三项：私聊上传图片（NodeImage 授权/
  PhotosPicker/气泡渲染 Markdown 图片）、回复/@我
  通知点头像进主页整行进帖子（删空壳系统 Tab、
  切号刷新）、搜索页历史置顶 + 热榜日/周/月
  （api.bimg.eu.org daily/weekly，月榜 monthly
  不可用时回退推荐页按浏览排序，不 invent 接口）。
- 第二部分 P0 全部：详情第 2 页不误认主楼；点赞/
  鸡腿/点踩单向 add 不发 remove（推翻 1.1.20 可取消，
  已操作再点提示暂不支持取消，收藏仍可切换）；
  星辰流水不取反 + exist_more；签到 random=false
  固定 + 读 gain；抽奖去重楼层对齐；WebFallback
  串行队列/超时取消/建连失败回调；多账号 Cookie
  只存会话类、切号/删号清状态；详情分页不漏末页/
  不覆盖互动态/触底重试；首页分类排序竞态 token；
  @用户名主页 uid=0 守卫 + 关注防连点；中文输入法
  组合态保护 + URL 强解包全改 guard/URLComponents。
- 第三部分 P1/P2 已落地：轮播回中/自动任务、回复
  编辑不重置分页、他人评论无重新编辑、自回复根楼
  防环、toast 非模态 banner、编辑器上传锁/预览隐藏
  工具栏/放弃确认、编辑资料采信服务端空字段（区分
  空串与字段缺失）、登录/图床授权 WebView 停止清理
  + 图床 Key 按账号隔离、抽奖时间钳制/前台刷新、
  用户主页 Tab 加载错误分页、受限帖提示 + 请求头/
  未登录映射、og:url 与 finalURL、会话 mine 判定/
  关注防误发/他人收藏守卫、后台任务单次完成、头像
  图片链接修复、commentTree/ANSI 缓存、顶底栏高频
  更新、图片内存磁盘缓存上限与并发槽位、Cookie 写
  Keychain 去抖、作者元数据独立时间戳、上传回调锁、
  JSON 键序一致、中文日期解析、readIDs 上限、语言
  判定、末页隐藏加载更多、标签 selected 钳制、切 Tab
  保活保留滚动位置。
- 未做/限制：作者元数据仍存 UserDefaults（只修独立
  时间戳过期）；并发多上传共用单个 progressHandler
  （只加锁未 per-task 拆分）；他人收藏接口不支持查
  他人（守卫报错不冒充）；受限帖因 parseDetail 非
  throwing 签名以提示正文块呈现。切 Tab 保活、热榜
  月榜回退、图床 Key 迁移需真机验证。
- 沙箱被 Cloudflare 挡，真实数据未在沙箱验证，
  以真机为准。

## 1.1.24 记录

- 按 sry 2026-12-13 提供的修改说明（基线 97f593c
  v1.1.23、无第三方来源/许可证标注）实施四项。
- 左滑返回：SwipeBackEnabler 改宿主视图
  didMoveToWindow/update 时沿 responder chain + 窗口
  遍历重新启用 interactivePopGestureRecognizer，
  delegate 加 transitionCoordinator 判断防转场卡死；
  PostDetailView 与 UserProfileView（隐藏导航栏的
  push 页）直接挂载，覆盖消息/搜索/历史/我的等
  独立 NavigationStack，不只 RootView。
- 通知跳楼层：NoticeItem 新增 floor 存 floor_id，
  MsgTarget.post 携带楼层透传 PostDetailView
  initialFloor；详情先拉第 1 页再加载目标页（翻页
  模式切目标页 preserveMain，连续滚动 ≤5 页补齐、
  >5 页直拉目标页合并，目标页失败不影响已显示
  内容），ScrollViewReader 定位 floor-<n> 居中 +
  2 秒高亮，目标在子楼时自动展开楼中楼（即使
  关闭自动展开设置）；楼层不存在/已删正常打开。
- 去掉详情顶栏分享按钮（推翻此前顶栏分享要求）：
  右侧只剩 44×44 更多菜单，复制帖子链接/ID、
  刷新、回复（编辑器）、编辑帖子都在菜单内；
  评论行分享按钮不变。
- 顶栏/底栏液态底色加深：iOS 26 UIGlassEffect
  加柔和冷灰 tint（浅 #E4E4E8 叠色 0.58 / 深
  #28282D 叠色 0.65，原 tint nil），iOS 17–18
  降级毛玻璃底色改浅冷灰（原 white 0.85 /
  black 0.7），描边加深（浅 black 0.10 / 深
  white 0.15，0.5pt）；保持液态玻璃透明感与
  滚动收缩行为，不改白实底/灰色底衬。
- 手势与玻璃效果沙箱无法验证，以真机为准。

## 1.1.25 记录

- 按 sry 2026-12-13 提供的开发文档（基线 97f593c
  v1.1.23、无第三方来源/许可证标注）实施顶栏与
  底栏自定义外观 + 缩回/固定，涉及 Settings.swift、
  ChromeViews.swift、ProfileViews.swift 三个文件；
  此前一组浅色数值已按他要求停止，未套用。
- 玻璃样式 4 种（液态常规/液态通透/经典毛玻璃/
  纯色半透明），iOS 17–18 自动降级（通透降超薄
  毛玻璃、常规降毛玻璃）；结构键（材质+日夜+
  降级强度）与 tint/底色原地更新分离，拖滑块/
  选色不重建 UIVisualEffectView。
- 颜色：自动冷灰（浅 #E3E3E8 / 深 #29292E）+
  6 组预设色 + ColorPicker 自定义取色；透明度
  0–95% 默认 58%、描边 0–28% 默认 10% 双滑块，
  实时生效、AppStorage 持久保存。默认值与 1.1.24
  现外观对齐：浅色 tint 基色与 alpha、浅色描边
  一致；深色 tint alpha 由 0.65 归一为文档默认
  0.58、深色描边由 white 0.15 归一为 0.10×1.4
  =0.14，iOS 17–18 降级底色 alpha 由 0.86/0.80
  归一为滑块值 0.58（可自行调回）。
- 缩回/固定：顶栏/底栏滚动自动缩回独立开关，
  关=固定（顶栏始终顶部、底栏始终展开），关闭
  瞬间 applyPinSettings 平滑复位；开=恢复既有
  滚动缩回（底栏缩成小胶囊后手动点展开规则
  不变）。设置入口「我的 → 顶栏与底栏外观」，
  带迷你顶/底栏实时预览卡（同参数渲染）与一键
  恢复默认外观与滚动行为。
- 玻璃效果沙箱无法验证，以真机为准。

## 1.1.26 记录

- 按 sry 2026-12-13 提供的界面改版与交互优化
  文档（基线 97f593c v1.1.23、无第三方来源/
  许可证标注）实施四项，涉及 DetailViews、
  HomeViews、Repositories、OtherViews、
  ProfileViews，并适配当前版另动 Networking
  （SessionStore.logout）与 SeeklyApp（未读徽标
  随账号刷新）；1.1.24/1.1.25 的通知跳楼层+
  左滑返回、详情无分享按钮、顶底栏自定义外观
  未回滚。
- 「刷新最新回复」去掉整行灰底，只留居中浅灰
  胶囊（底色 0.12、上下留白 20）。
- 下拉刷新可见转圈：首页顶栏下方进度行
  （vm.refreshing，下拉/刷新按钮都可见）；
  详情页顶部进度行只在下拉触发时显示
  （pullRefreshing，触底加载/翻页不在顶部
  冒转圈顶开正文，文档原案为 vm.loading）。
- 消息改版：去掉分段控件，顶部三宫格
  （回复我的橙/@ 我的蓝/我的评论绿，回复与
  @ 带未读角标，unreadBreakdown 拆
  /api/notification/unread-count）+ 下方直接
  私聊列表，未登录居中登录引导；独立
  NoticeListView 承接回复/@我，点头像进主页、
  整行跳帖子定位楼层（initialFloor），切号
  清旧列表不残留。我的评论复用现有
  MyContentListView（userPosts tab=comments
  真实数据），无新接口；已登录但 currentUser
  未拉到时先补拉再进。私聊发图/气泡图片不变。
- 「我的」底部红色「退出登录」+二次确认；
  确认走 SessionStore.logout 只移除当前账号
  登录态、其他账号保留、界面回未登录态
  （文档原案 removeAccount 会自动切到下一个
  账号，故适配为独立 logout）；底栏未读徽标
  随 currentID 变化刷新不残留。
- 沙箱被 Cloudflare 挡，真实数据无法验证，
  以真机为准。


## 1.1.27 记录（2026-12-13）

- 性能修复（按 sry 文档）：首页/详情隐藏系统 UIRefreshControl 菊花
  （保留下拉手势，只留自定义「正在刷新…」）；详情首屏缓存快填秒开、
  作者等级/天数/标签后台异步增量回填（authorMeta 去 600ms 重试）；
  WebFallback didFinish 先探测、非 CF 挑战页直接返回（去掉固定
  1.5 秒等待）；通知跳多页 withTaskGroup 并发拉取。
- 软件更名：显示名由 Seekly 改为「觅节」（觅=seek、节=节点，
  取 NodeSeek 之意），桌面名与关于页统一；bundle ID
  com.example.nodeseekswift 不变，覆盖安装登录态与设置不丢。
  代码内部类型名与仓库名不变。
- App 图标：新设计 1024×1024（橙色渐变底 + 白色节点连线构成
  字母 N，节点为橙芯圆环），代码矢量绘制生成，无透明通道，
  接入 Assets.xcassets/AppIcon。


## 1.1.28 记录（2026-12-13）

- 软件更名：显示名由「觅节」改为 NSMJ（sry 指定），桌面名
  （CFBundleDisplayName）与 README 统一，用户可见处觅节字样
  清除；bundle ID com.example.nodeseekswift 不变，覆盖安装
  登录态与设置不丢。图标保持 1.1.27 的 N 节点图标不变，
  代码内部类型名与仓库名不变。
- 「我的」紧凑化（按 sry 文档，基线 7fb69fc v1.1.27）：
  头部头像 68→52、用户名 20→17、数据行/介绍区收紧，
  八宫格图标圆圈 56→42、行距 22→14，设置行高收紧
  （rowIcon 32→28、行内边距 11→9）；删除最下方
  「觅节 · 自己写的…」文案，退出登录保留。
- 「布局大小」滑块与示例移至二级页 LayoutSizeSettingsView，
  设置页只留入口行（当前百分比）；调节实时生效、持久保存，
  旧值保留。
- 外链默认内置 Safari：新增 ExternalLinkOpener
  （SFSafariViewController）替换 CommonViews 全部 4 处
  UIApplication.shared.open（正文/评论 handleLink、
  /jump?to=、签名/介绍/Readme 富文本）；设置新增
  「链接打开方式（内置 Safari/系统浏览器）」默认内置。
  非网页协议交系统；站内 @/帖子/主页仍原生导航，
  站内非帖子页仍登录态内嵌 WebView，抽奖/图床授权
  等既有网页流程不变。
- 顶栏与底栏玻璃高度独立可调：topBarHeight 36–60
  （默认 46 = 当前高度）、bottomBarHeight 52–80
  （默认 64 = 当前高度）滑块 + 预览卡实时联动，
  首页顶栏胶囊圆角/选中 pill 内边距与顶部占位
  （topBarH + 16）随高度联动，底栏展开/收起高度与
  圆角联动；恢复默认一并重置高度。与自定义外观
  （样式/色板/透明度/描边/缩回开关）共存。
- 沙箱验证不了真机效果，以真机为准。
- 图片点击预览与下载（按 sry 第二份文档，与上五项同版）：
  RemoteImageView 点击全屏预览 ImageLightboxView（双指缩放、
  双击放大、保存相册、系统分享，预览拉 4096 高清图）；
  贴纸/徽章小图同样可点预览。project.yml 补
  NSPhotoLibraryAddUsageDescription 相册写入权限。
- 帖子三点菜单「回复（编辑器）」改「回复」，新增
  「打包成 PDF」：UIGraphicsPDFRenderer A4 排版标题/作者/
  原帖链接/正文/配图/已加载评论，ShareSheet 保存分享；
  适配补强：标签页内图片递归收集、相对图片 URL 补全、
  超长文本切块分页不截断、ANSI 转义码剥除。

## 1.1.29 记录（2026-12-13）

- 底栏缩回恢复正圆（按 sry 文档，基线 ddbe86d v1.1.28）：
  tabBar 收起目标宽高统一 52×52（原宽度比高度多 6pt 成
  扁椭圆），与右侧悬浮按钮对称；展开高度仍跟随
  bottomBarHeight 设置，缩回手动点展开与缩回开关不变。
- 滚动横幅紧凑化：PinnedPostRow 去掉标题与作者行之间
  Spacer，用户名贴紧标题（VStack 间距 6→4、作者行
  vertical padding 2→1、底部 padding 6→2，均 ×layout）；
  轮播高度 94→76（×layout×字号 scale），圆点指示器
  留白改 top 2/bottom 6，底部分割线去 top padding。
  两行标题+元信息在布局大小大档位下高度公式仍不裁切。
- 视觉效果沙箱验证不了，以真机为准。

## 1.1.30 记录（2026-12-13）

- 帖子一键发起抽奖（按 sry 文档，基线 ddbe86d v1.1.28，
  当前版 1.1.29 底栏正圆+横幅紧凑不回滚）：仅楼主时
  详情右上角 ... 菜单「编辑帖子」下显示「抽奖」，
  CreateLotterySheet 弹窗配置奖品数目（默认 1）、
  起始楼层（默认 1）、开奖时间（默认 24 小时后、
  不早于当前）、楼层去重默认开（duplicate=false），
  开奖链接实时预览；确定后拼官方 /lucky 链接追加到
  正文 rawContent 最下方另起新行，调用现有
  editDiscussion 保存（标题/分类/可见等级原样，
  rank = detail.requiredLevel ?? fallbackRank），
  rawContent 为空拦截防清空，失败弹真实错误不关弹窗，
  成功关弹窗提示并刷新详情渲染抽奖卡片。
- 适配补强：正文已有本帖开奖链接时替换旧链接、
  移除多余同帖链接，不叠出两个开奖链接（弹窗内有
  提示文案）；引用别人抽奖帖的链接不算、不替换。
  提交时再校验开奖时间晚于当前。
- 沙箱被 Cloudflare 挡，真实编辑保存验证不了，
  以真机为准。

## 1.1.31 记录（2026-12-13）

- 按 sry 文档（基线 ddbe86d v1.1.28，当前版 1.1.30
  底栏正圆/横幅紧凑/一键抽奖不回滚）四项：
- 首页刷新结果提示胶囊：下拉/刷新按钮成功后对比帖子
  id，有新帖「更新了 XX 条帖子」、无新帖「已是最新」，
  顶栏下方主题色胶囊 1 秒自动收起不拦点击；切分类/
  排序取消本次 load 返回 false、失败也不误弹。
- 收藏列表不显示头像与用户名：PostRow 新增 showAuthor
  参数（默认 true），收藏页传 false，只留标题与等级
  徽标，点行进帖子不变，其他列表不受影响。
- 顶栏完全隐藏：topHideDistance 改动态计算（实时顶部
  安全区 + 当前顶栏高度 + 6 间距 + 24 阴影描边余量），
  categoryBar 加二值透明度兜底（完全移出置 0、过渡
  期间保持 1 不破坏玻璃折射）；缩回开关关=固定时
  topOffset 恒 0 不隐藏，自定义外观/高度共存。
- 编辑栏重构（对照 NodeSeek 四个语法帖）：移除提示/
  公式/提及按钮与重复项，折叠改官方 :::details、
  Tabs 补分页空行，新增并排图双图模板，表格改居中
  对齐模板，任务清单改名；展开面板全宽 4 列 × 3 行
  圆角卡片网格，表情/展开/收起键盘收进工具栏底栏
  与表情面板互斥；常驻栏保留图片（只上传）/粗体/
  斜体/删除线/链接/代码，发帖模式展开栏以粗斜体
  替换重复预览。图片上传、展开格式、键盘收起、预览、
  NodeImage、分类/可见等级、编辑回填保留；@ 可手动
  输入，提及按钮按文档移除。
- 视觉与编辑效果沙箱验证不了，以真机为准。

## 1.1.32 记录（2026-12-13）

- 按 sry 文档（基线 ddbe86d v1.1.28，当前版 1.1.31
  底栏正圆/横幅紧凑/一键抽奖/刷新胶囊/收藏去头像/
  顶栏完全隐藏/编辑栏重构不回滚）四项：
- 修「重新编辑」键盘闪退/界面闪烁：评论编辑与回复某楼
  弹窗从 LazyVStack 内的 CommentRow 提升到 PostDetailView
  根视图（editingComment/replyingComment sheet(item:)），
  回调上抛、子楼递归透传；保存后 refreshLatest 不变。
- 编辑栏：折叠模板改官方 ::: details 带空格写法（覆盖
  1.1.31 的 :::details，点击展开详细内容/这里是被隐藏
  的内容，选区落在正文）；标题/引用点击递增嵌套
  （cycleLinePrefix，标题 # 1–6 级、引用 > 1–3 级，
  到上限再点清除）；补齐 5 种 Callout「提示框」菜单
  （NOTE/TIP/IMPORTANT/WARNING/CAUTION 含自定义标题，
  及 - 默认收起 / + 默认展开可折叠）。1.1.31 按当时
  文档移除提示，本版按新文档加回 Callout；公式/@提及
  按钮等其他已移除项未加回。适配：展开网格加提示框
  后仍 4×3 共 12 项，预览（回复模式）/粗斜体（发帖
  模式）移常驻底栏横向行末尾。
- 解析层：blockKids 补 details；div/details/blockquote
  识别 Callout（data-callout/data-callout-type、
  callout-*/markdown-alert-*/alert-* 类名，details 的
  open 决定 +/-，标题取 callout-title/markdown-alert-
  title/summary）；普通 <details> 取 summary 为标题。
  适配补强：正文图片以 Markdown 图片行编码进块内、
  渲染层拆行出图，文末图片兜底去重识别该编码，
  图片不外泄到帖子底部、折叠收起不露图；@/链接
  经 inlineText 保留，行为与正文一致。
- 渲染层：details 可点击折叠/展开（chevron 旋转）；
  Callout 5 色（NOTE 蓝/TIP 绿/IMPORTANT 紫/WARNING
  黄/CAUTION 红）+ 图标 + 自定义标题，+/- 可折叠
  （- 默认收起、+ 默认展开）；Markdown 预览同步解析
  +/- 与自定义标题，并补 #####/###### 标题与 >>/>>>
  嵌套引用预览；PDF 导出 Callout 只印标题、折叠/
  Callout 内图片一并收集绘制。折叠状态块内 @State，
  不串帖。
- 沙箱验证不了真机效果，以真机为准。

## 1.1.33 记录（2026-12-13）

- 按 sry 文档（基线 ddbe86d v1.1.28，当前版 1.1.32，
  1.1.29–1.1.32 改动不回滚）五项：
- 板块排序与隐藏：设置新增「板块排序与隐藏」管理页，
  拖拽排序 + 开关隐藏（「全部」常驻不可隐藏），持久
  保存可恢复默认；首页顶栏按 visibleCategories 展示，
  当前选中被隐藏时自动切回第一个可见板块。只影响
  首页顶栏，发帖分类选择不受影响。
- 首页悬浮按钮隐藏：设置新增「首页悬浮按钮」，刷新/
  排序/发帖三个悬浮按钮可分别隐藏，全部关闭整组
  不渲染不留占位；下拉刷新不受影响。
- 收藏元信息回填：收藏作者/时间本地持久化缓存
  （FavoritePostMeta，local.favMeta），收藏列表先本地
  缓存/浏览历史即时回填头像、用户名、时间，未命中
  后台最多 3 并发拉详情补齐并持久化；浏览帖子时
  顺手沉淀元信息。未回填前不显示占位假数据（覆盖
  1.1.31 收藏隐藏头像用户名的做法）。
- 帖子列表长按 Peek & Pop：PostRow 原生 contextMenu
  预览主楼正文前 8 个块，菜单打开帖子/复制链接/ID；
  普通点按仍直接进帖子。
- 详情关注/屏蔽快捷按钮：主楼 + 评论用户名同行最
  右侧 24×24「+/✓」关注与「⊘」屏蔽圆形图标按钮，
  自己的帖子/评论不显示；状态进详情时拉关注/屏蔽
  名单同步，同一作者多处实时同步；关注走
  setFollowing（/api/fans/add|del），屏蔽走
  block-list/add|del，屏蔽/解除均二次确认防误触，
  失败 toast 真实错误不假成功，未登录先登录。
- 沙箱验证不了真机效果，以真机为准。

## 1.1.34 记录（2026-12-13）

- 按 sry 文档（基线 ddbe86d v1.1.28，当前版 1.1.33，
  1.1.29–1.1.33 改动不回滚）三项：
- 帖子长图方形折叠：非贴纸、高宽比 >= 1.5 且满宽完整
  高度超过方形边长（min(容器宽, 360)）1.15 倍的长图，
  默认方形显示上半部分（scaledToFill 顶部对齐裁切）+
  底部 48–52pt 渐变 + 左下「长图 · 点击看全图」标签；
  右上角「展开/收起」胶囊原地平滑展开完整高度（不做
  420 压缩），独立 Button 不触发全屏预览；点图片本体
  仍 ImageLightboxView 全屏缩放/保存。maxPixel
  1200→2400。展开状态每图独立、换 URL 重置不串图/帖。
  适配：声明小高度（<=60）的 SVG 徽章/行内小图排除；
  私聊气泡图关掉折叠（allowLongImageFold: false）保持
  原 maxHeight 封顶；贴纸/普通图不受影响。
- 发起抽奖方案 A 居中浮窗：原 sheet+Form 改详情根视图
  overlay 居中液态毛玻璃浮窗（最大宽 344、圆角 26、
  ultraThinMaterial + 高光描边 + 投影，点遮罩收起）；
  礼物徽章标题栏、奖品数目/起始楼层双列数字卡、开奖
  时间卡（1小时后/今晚20点/24小时后/3天后快捷胶囊 +
  紧凑 DatePicker）、楼层去重开关卡、可折叠链接预览、
  取消/确定并保存双按钮。配置与保存逻辑不变：步进 +
  直接输入（保留原输入方式）、已有开奖链接预填参数并
  替换旧链接防叠加、rawContent 为空拦截、标题/分类/
  可见等级不变、失败浮窗内显示真实错误。适配：无旧
  链接默认仍 24 小时后（原默认，非文档示例的 1 小时）；
  浮窗内容可滚动并按安全区居中，数字键盘弹出不遮挡
  输入与确定按钮；保存中遮罩/取消不可收起。
- 回复展开编辑器方案 A：回复/重新编辑自定义顶栏
  （圆形 ✕ 放弃确认 / 居中「编辑·预览」液态分段胶囊
  原地切换 / 主题色发送胶囊），回复上下文轻胶囊
  （回复主楼 · 作者 / 回复 #楼层 @作者 + 字数）；底部
  悬浮毛玻璃常驻条（图片只上传/B/I/S/链接/代码/粗斜
  体横向滚动 + 表情/格式/收起键盘），展开格式改浮岛
  分组卡片（基础排版：标题/引用/无序/有序/任务清单/
  分割线；进阶模块：代码块/表格/并排图/折叠/Tabs/
  提示框，3 列浅色底图标徽章），表情面板同浮岛样式
  且与格式抽屉互斥；预览改原地切换，移除二次预览
  Sheet。编辑能力不变：标题/引用点击递增、Callout
  5 种菜单 + +/-、折叠/Tabs/表格/并排图模板、NodeImage
  上传、键盘收起、发帖分类/可见/回填（发帖顶栏与
  编辑/预览 Tab 保留，底栏/抽屉同步浮岛样式）。弹窗
  挂载层级不变，不破坏 1.1.32 重新编辑键盘修复。
- 沙箱验证不了真机效果，以真机为准。

## 1.1.35 记录（2026-12-13）

- 按 sry 文档（基线 ddbe86d v1.1.28，当前版 1.1.34，
  1.1.29–1.1.34 改动不回滚）两项：
- 编辑器遮挡修复：键盘与格式抽屉/表情严格互斥（点
  抽屉/表情先 resignFirstResponder 收键盘；监听
  keyboardWillShow 自动关抽屉/表情，willHide 复位）；
  顶栏（postHeader/replyTopBar）挂 safeAreaInset(.top)
  钉死不被顶出裁切，底栏+抽屉/表情挂
  safeAreaInset(.bottom) 自动贴合键盘上沿完整显示；
  键盘态发帖分类/可见两行折叠为单行胶囊摘要
  （板块 · 公开/Lv/私密 + 修改板块/权限，点开展开，
  键盘收起复位）；正文区 minHeight 110 +
  layoutPriority(1)，抽屉 ScrollView maxHeight 210、
  表情面板 maxHeight 180 兜底；发帖/编辑帖子/重新
  编辑默认不展开抽屉（回复展开入口的 expandFormats
  保留）。浮岛样式与编辑能力不变（图片只上传、
  Callout、折叠、标题/引用递增、预览胶囊），弹窗
  挂载层级不变，不回滚 1.1.32 重新编辑键盘修复。
- 「我的」点等级进今日进度页：头部头像/用户名/UID
  行仍进个人主页，等级徽标独立 NavigationLink 进
  LevelProgressView（不加 hidesBottomBar，底栏保留
  可见，内容底部留 110 不被遮挡）；四项橙色细进度
  条：等级进度（官网 100×lv²，Lv6 满级 100%）、
  今日发帖可得鸡腿（上限 4）、今日评论可得鸡腿
  （上限 20）、今日免费投喂鸡腿（共 3）。数据源：
  等级/余额走 getInfo（PostRepository.user）真实
  数据；今日发帖/评论/免费投喂走真实鸡腿流水
  /api/account/credit/page-N（CreditRecord 新增
  rawTime，parseNSDate 按北京时间解析，含相对时间/
  时间戳；最多翻 5 页遇昨日记录停，解析不了的记录
  不计入不编造）；免费投喂另有本地北京时间日计数
  DailyFreeFeedTracker（主楼/评论加鸡腿成功回调
  记录），与流水统计取最大值。加载中显示统计中，
  流水拉取失败显示失败原因 + 重试，不显示假 0；
  下拉可刷新。适配：文档 ProfileRepository 在现版
  为 PostRepository.user(uid:)；coin/level 未知时
  显示加载中不兜底假 Lv0/0。
- 沙箱验证不了真机效果，以真机为准。

## 1.1.36 记录（2026-12-13）

- 按 sry 文档（基线 ddbe86d v1.1.28，当前版 1.1.35，
  1.1.29–1.1.35 改动不回滚）两项：
- 今日进度纯服务端数据：彻底移除本地
  DailyFreeFeedTracker（Models 计数枚举、DetailViews
  主楼/评论加鸡腿成功回调、LevelProgressView 本地
  取最大值全部删除，无任何 UserDefaults 计数）；
  等级/余额走 getInfo（PostRepository.user），今日
  发帖（上限 4）/评论（上限 20）/免费投喂（共 3）
  全部从鸡腿流水 /api/account/credit/page-N 按北京
  时间今日 00:00 聚合（最多 5 页，遇昨日记录停）。
  免费投喂识别改文档规则：我投出 diff <= 0（免费
  额度内 0、超额为负，别人投给我 diff > 0 不误计），
  排除内版/内板/私有/私密/签到/抽奖/发帖/评论理由，
  命中投喂/加鸡腿/鸡腿/打赏/赞赏/赠送/award/chicken
  计 1 次，min(3, …)。LevelProgressView 绑定
  session.currentID，切号自动重拉；失败显示原因 +
  重试，不假 0。适配：时间解析不了的流水记录仍不
  计入今日（沿用 1.1.35 防旧流水误算，文档代码为
  照常计数）；coin/level 未知仍显示加载中不兜底假
  Lv0/0；文档 ProfileRepository 在现版为
  PostRepository.user(uid:)。
- 发帖页原生「发起投票」：编辑/预览同行右侧「发起
  投票/已附投票」胶囊按钮（发帖与编辑帖子模式均
  显示），VoteCreateSheet 配置标题、2–10 个选项、
  允许多选、公开投票人；创建直连官方
  POST /api/vote/info {title, multiple, isPublic,
  items}，x-dynamic-sign = SHA-1(POST + "\n\n" +
  完整URL + "\n\n" + UA + "\n\n" + 原始JSONBody)
  （复用既有 DynamicSign，源自官网 vote JS 与
  NS Connect 签名算法）；同一份 sortedKeys JSON
  Data 同时用于签名与发送保证字节一致，为此
  HTTPClient 新增原始字节 request 方法（现版只有
  requestJSON 字典序列化，无法保证签名字节即发送
  字节），额外带 X-Requested-With 与其他接口一致。
  成功取 vote.id（兜底 id/voteId/vote_id）后在正文
  光标处插入 nsapp://vote?id=<id> 独立成行；失败
  弹窗内显示真实错误、不插入无效链接；标题为空/
  选项少于 2 项本地拦截。详情页暂无投票卡片原生
  渲染（文档未涉及），nsapp:// 链接在详情的呈现
  以真机为准。
- 沙箱被 Cloudflare 挡，投票接口签名/响应与流水
  真实 reason 措辞验证不了，未真机测过，以真机为准。

## 1.1.37 记录（2026-12-13）

- 按 sry 两份文档（当前版 1.1.36，1.1.29–1.1.36
  改动不回滚）三项：
- 发起投票方案 A 居中液态毛玻璃浮窗
  VoteCreateModalView，替代 1.1.36 的 Form sheet，
  EditorSheet overlay 居中弹出（最大宽 344、圆角 26、
  点遮罩/✕/取消收起）；渐变徽标标题栏、投票主题卡、
  选项卡（2–10 项、编号徽章、删除/虚线添加）、允许多选/
  公开投票人双列开关卡、取消/创建并插入双按钮；创建
  逻辑不变（POST /api/vote/info + x-dynamic-sign，
  成功插入 nsapp://vote?id= 独立成行，失败浮窗内真实
  错误不插入无效链接，提交中不可关闭）。适配：浮窗外层
  沿用抽奖浮窗的可滚动居中（GeometryReader + ScrollView
  + scrollDismissesKeyboard），键盘弹出不遮挡输入与
  「创建并插入」；卡片本体点击不穿透遮罩。
- 今日进度改接官方 GET /api/progress/today（对照开源
  客户端 chentyke/iNod，MIT，核实字段
  postBonusCount/maxPostBonusCount、
  commentBonusCount/maxCommentBonusCount、
  freeLikeUsed/maxFreeLike），不再翻鸡腿流水猜文案，
  1.1.36 的流水聚合 DailyCreditProgress 删除；兼容字段
  顶层或 data 包裹、snake_case 兜底，上限缺失兜底
  4/20/3，字段缺失报错。LevelProgressView 消费
  DailyProgressData，上限用服务端返回值；等级/余额仍
  getInfo（PostRepository.user）；dailyLoaded 前不展示
  不假 0，失败显示原因 + 重试，绑定 session.currentID
  切号自动重拉（适配：保留现版 coin/level 未知加载中、
  不兜底假 Lv0/0 与底栏留白，文档 ProfileRepository
  在现版为 PostRepository.user(uid:)）。
- 修帖子滑到底部跳回一楼，三处协同：①ImageLoader 的
  memory 改 nonisolated 并暴露 cachedSync 同步读内存
  缓存（key 与 image(url:maxPixel:) 一致）；②
  RemoteImageView 新增 init 首帧同步命中缓存预填
  image/loadedURL，全局 sizeCache 记住图片尺寸，未出图
  占位高度复用缓存尺寸（长图折叠/展开、声明宽高、
  声明小图与私聊关折叠规则与 isLongImage 一致），
  load() 已加载同图直接返回、仅 URL 真改变才清图；
  ③PostDetailView 外层 LazyVStack 改普通 VStack 主楼
  不被卸载重建，仅评论列表包独立 LazyVStack。长图
  方形折叠/图片预览/楼中楼/连续滚动与翻页不变。
- 沙箱被 Cloudflare 挡，/api/progress/today 与投票
  接口真实响应、滑到底修复的真机手感验证不了，未真机
  测过，以真机为准。

## 1.1.38 记录（2026-12-13）

- 1.1.37 构建失败根因与修复（sry 文档复盘）：连续 5 次
  失败——VoteCreateModalView body 嵌套过深类型推断超时、
  卡片填充色 .opacity 缺显式类型重载歧义、.background
  圆角矩形填充色推断歧义、选项行表达式过复杂、
  withAnimation 内 options.remove(at:) 返回值推断歧义
  （ambiguous use of 'remove(at:)'）；main 77f859f 改
  `_ = options.remove(at: idx)` 丢弃返回值后 run
  49063057256 BUILD SUCCEEDED，1.1.37 代码已在仓库，
  只是 IPA 未下载交付。防踩坑规范：withAnimation 内带
  返回值方法用 `_ =` 丢弃、复杂视图拆小计算属性/私有
  struct、背景描边色显式 Color 不裸写 .opacity。本版
  以仓库 77f859f 为准同步本地（核对 22 文件一致、
  投票浮窗/今日进度官方接口/滑到底修复都在）再叠加。
- @我/回复我已读同步：MessageRepository 新增
  markNoticeViewed（POST /api/notification/at-me/
  markViewed {"atMe":[id]}、reply-to-me/markViewed
  {"replys":[id]}，注意 replys 拼写）、
  markAllNoticesViewed（?all=true）、markMessagesViewed
  （message/markViewed {"messages":[id]}），均带
  Referer/Origin/csrf-token 头（接口对照开源客户端
  tyrad/nodeseek，MIT）；notifications 楼层解析兜底
  floor_id→floor。NoticeListView 点击通知乐观清红点
  并提交已读、失败回滚红点，右上角「全部已读」
  乐观清零失败回滚+报错；成功广播 nsUnreadDidChange，
  MessagesView 三宫格角标与底栏消息徽标实时刷新，
  从通知/私信返回消息首页也刷新角标。适配：私信进
  对话页把对方未读消息 markMessagesViewed 后广播
  （文档列了 message 接口但代码未接，本版接上；
  ChatMessage 新增 viewed 字段，标记失败不假清，
  广播按服务端真实计数刷新）。
- @我/回复我进帖子定位楼层修复：DetailViewModel
  load 目标楼层缺失时邻页兜底（clampedPage±1，删楼/
  编号偏移），新增 rootFloorContaining 找父根楼；
  PostDetailView 三阶段跳楼层（等首帧→先滚父根楼
  物化 LazyVStack 子楼→滚目标楼层居中高亮→380ms
  后二次校准防图片排版漂移→2.5 秒淡出高亮），
  楼中楼自动展开沿用 autoExpandForFloor。
- 私信对话页 ChatView UI 优化：systemGroupedBackground
  分组画布、居中时间分隔胶囊（首条/相隔≥5 分钟/
  文案变化，ChatMessage 新增 createdAt，取消气泡下
  重复时间）、连续消息分组（同组间距 4、跨组 14，
  组首 34pt 头像、非对称气泡圆角，对方头像与导航栏
  头像+昵称点击进主页）、对方气泡卡片白+细描边、
  自己气泡主题色渐变、毛玻璃底部输入栏+圆形上箭头
  发送按钮、长按复制、随滑收键盘。拆小视图
  ChatMessageRow/ChatBubbleContent/messageCell/
  chatInputBar 防类型推断超时。私信发图（NodeImage
  授权/上传插入 Markdown 图）与气泡图片渲染不变。
- 沙箱被 Cloudflare 挡，markViewed 接口真实响应、
  红点/角标联动、跳楼层与私信 UI 真机效果验证不了，
  未真机测过，以真机为准。

## 1.1.39 记录（2026-12-13）

- 私信对话页方案 A（sry 文档）：隐藏系统导航栏
  （.navigationBarHidden + SwipeBackEnabler 保留左滑
  返回，与 PostDetailView 一致），液态玻璃三段悬浮
  顶栏（safeAreaInset .top + 顶部渐变遮罩：左 40×40
  圆形返回、中头像 28pt+昵称胶囊点进 UserProfileView、
  右 40×40 ··· 菜单：查看对方主页/刷新私信记录/
  屏蔽对方二次确认，屏蔽走现有 PostRepository
  .blockMember(name:) 真实接口，失败在底栏上方显示
  真实错误、成功 toast「已屏蔽」）；底部悬浮液态玻璃
  胶囊输入栏（safeAreaInset .bottom，单一
  glassCapsule radius 24 容器：圆形图片上传键+
  1~5 行多行输入+圆形主题色上箭头发送，键盘贴合、
  左右留白 12 底部 8）；时间分隔胶囊中文化
  （chatTimeLabel 基于 ChatMessage.createdAt：
  刚刚/今天 HH:mm/昨天 HH:mm/M月d日 HH:mm/
  yyyy年M月d日 HH:mm，无 Date 回退 timeText 且
  just now 译刚刚；新发送消息 timeText 改「刚刚」）。
- 适配：保留 1.1.38 的进对话 markMessagesViewed
  已读标记与 nsUnreadDidChange 广播（文档 load()
  未含此逻辑，未照抄覆盖）；复用现有
  messageCell/ChatMessageRow/ChatBubbleContent/
  photoButton/sendButton/emptyPlaceholder 拆小视图，
  背景色显式 Color，防类型推断超时。底栏显隐保持
  现状（hidesBottomBar 不变）。
- 沙箱被 Cloudflare 挡，屏蔽接口真实响应、顶栏/
  输入栏键盘贴合与左滑返回真机效果验证不了，
  未真机测过，以真机为准。

## 1.1.40 记录（2026-12-13）

- 系统通知与私信气泡 Markdown 链接渲染（sry 文档）：
  [评论](url)/[用户名](url)/[新的帖子](url) 不再暴露
  原始文本，chatAttributedText 纯文本解析 [文本](url)
  与裸链接为可点击富文本，复用 RichTextUIView
  （UITextView + primaryActionFor 委托拦截，真机不掉
  系统 Safari）；对方气泡橙色、自己气泡白色带下划线
  保对比度，长按复制保留原始文本。ChatView 统一
  navTarget 路由：RichLink.handle 新增 onPostFloor
  回调解析 post-{id}#楼层 fragment，点击原生跳
  PostDetailView(initialFloor:) 定位高亮，/space 与
  /member 进 UserProfileView，其余站内页登录态
  SiteWebView sheet，真外链按链接打开方式设置
  （ExternalLinkOpener 内置 Safari/系统）。
  RichTextUIView 新增 linkColor/linkUnderline/
  shrinkToFit 带默认值参数，旧调用零侵入；短消息
  气泡按内容收缩宽度不拉满整行。
- 适配：文档的 InAppWebView 现版不存在，站内网页
  sheet 用现有 SiteWebView（同 RichTextView）；
  shrinkToFit 宽度用 attributedText boundingRect
  量真实行宽（UITextView.sizeThatFits 短文本可能
  回满宽）；nsAttributed 补 underlineStyle 透传，
  linkTextAttributes 下划线由 linkUnderline 控制；
  裸链接尾随中英文标点不进链接。私信发图/已读
  标记/三段顶栏/悬浮底栏/气泡分组不变，workflow
  release_version 手动发版机制不动，本版只构建
  不发 Release。
- 沙箱验证不了真机点击与气泡宽度效果，未真机
  测过，以真机为准。

## 1.0 记录（2026-12-13）

- 软件更名：显示名由 NSMJ 改为 Ns--（sry 指定，
  曾用名 NSMJ，再之前为觅节），桌面名与用户可见处
  统一为 Ns--；图标换为 sry 提供的黑底白色 N 节点图
  （处理为 1024×1024 无透明通道 AppIcon）。
- 版本按 sry 要求重置为 1.0（build 1），功能与
  1.1.40 一致，仅改名/换图标/重置版本。
- 构建包名与 Release 附件名改为 Ns---<版本>.ipa
  （workflow 打包与发版命名同步修改，以后发版附件
  均为 Ns---x.y.ipa）。
- bundle ID 保持 com.example.nodeseekswift 不变，
  覆盖安装不丢登录与设置。

## 1.1 记录（2026-12-13）

- 前台消息实时轮询（参考开源客户端 chentyke/iNod
  的纯前台协程轮询方案，未自创接口）：全局底栏
  红点在前台且已登录时进前台立刻查一次、之后每
  30 秒静默轮询 unread-count，变化广播
  nsUnreadDidChange，退后台/切号自动取消；消息
  首页切回前台/收到广播/从二级页返回时静默刷新
  三宫格角标与私信列表，不触发 loading 闪烁；
  私聊页前台每 10 秒静默拉新消息，有变化才更新
  并滚到底部，不影响输入草稿，退出/退后台停止。
- 适配：新增 unreadCountIfAvailable /
  unreadBreakdownIfAvailable，轮询与静默刷新请求
  失败保留旧红点/角标，不把网络抖动误清零、不
  广播假变化，与已读标记/全部已读不打架；私聊
  轮询拉到对方新消息顺手 markViewed 再广播，
  免得正看着对话底栏亮红点；轮询期间发送/上传
  图片时跳过本轮。夜间免打扰与后台本地通知
  （NotifyService）现状不变，未登录不轮询。
- 帖子详情主楼独立模块改造（sry 文档，同版
  重建）：详情页底改浅灰 systemGroupedBackground
  （顶栏与 8pt 隔离带透出），主楼抽
  mainPostSection 纯白独立模块（标题 23→20pt、
  楼主头像 42→38pt），评论区头与列表同落纯白
  模块，分页/刷新最新回复在模块下方落浅灰底。
  适配：自定义背景底色优先于浅灰底、模块底
  不变不打架；深色模块用
  secondarySystemGroupedBackground 与纯黑页底
  分层；不用 VStack 包裹 LazyVStack（嵌套会让
  懒加载失效），头与列表各自铺模块底，主楼
  仍外层普通 VStack 非懒加载，滑到底不跳
  楼层 1 修复不回归。
- 版本 1.1（build 2），本版只构建不发 Release。
- 沙箱验证不了真机轮询效果，未真机测过，以真机
  为准。

## 1.2 记录（2026-12-13）

- 多选图片上传最多 9 张（sry 文档）：新增公共助手
  MultiImageUploader（Repositories.swift），发新帖/完整
  回复编辑器、帖子底部快捷回复、私信对话三处统一
  photosPicker maxSelectionCount 9，按选择顺序逐张
  串行上传（防 NodeImage 限流），进度「上传中 i/N」
  （编辑器进度条文案、快捷回复/私信 toast），单张
  失败不中断、已成功图片照常插入并提示失败张数；
  上传结束清空勾选态，上传中同步置标志防重复提交。
  NodeImage 未授权仍先走授权页，授权后自动打开相册。
- 长图折叠精修（sry 文档方案一）：方形折叠高度
  360→260pt，底部两段渐变+左下标签改为三段柔和
  渐变（0/0.52/0.82，高 76）+ 居中毛玻璃胶囊
  「长图 · 点击看全图缩放」；右上角展开/收起与点
  图片本体全屏缩放不变，贴纸/SVG 徽章/私聊图
  不受影响。
- 适配：编辑器/快捷回复在 onChange 同步置 uploading
  标志再起 Task（文档在 Task 内置，防连点重复选图
  竞态）；私信多选成功多张时补 toast 提示（与快捷
  回复一致）。头像更换（ProfileViews）仍单选，未动。
- 版本 1.2（build 3），本版只构建不发 Release。
- 沙箱验证不了真机多选上传与长图样式，未真机测
  过，以真机为准。
- 表格并排图渲染修复（sry 文档，同版并入）：详情
  HTML 表格单元格保留 img 编码回 ![图片](url)，
  collectImageURLs 表格正则去重防文末重复追加；
  MarkdownRender 表格行聚合移到 imageURL 判断之前
  合并连续表格行；BlocksView .table 改
  MarkdownTableBlockView 原生网格（2-3 列等宽并排
  图含长图折叠/点击全屏，超 3 列横向滚动，普通
  文字表格同升级）。预览与详情都修。适配：文档
  frame(width:maxWidth:) 同调用不合法，拆两层 frame。
- 系统菜单中文化（sry 文档）：project.yml 补
  developmentLanguage zh-Hans 与
  CFBundleDevelopmentRegion/CFBundleLocalizations
  （zh-Hans、en），长按选字菜单/相册/日期选择器
  等系统控件恢复中文。
- 构建修复：首轮 Actions 失败三处——Repositories
  只 import PhotosUI 找不到 PhotosPickerItem（补
  import SwiftUI）；编辑器/详情 body 内多选闭包致
  类型推断超时（抽 handlePickedPhotos 独立方法）。
- 长图展示方式设置（sry 文档，同版并入）：我的→设置
  新增「长图展示方式」三模式——square 方形遮罩
  （默认，260pt 截顶+三段渐变+展开/收起）/ thumb
  缩略小图（宽上限 150、高上限 260，超细长图保底
  100 宽顶部裁切，底部「长图」胶囊，无展开按钮）/
  full 原图直出（满宽完整比例不折叠）；@AppStorage
  set.longImageMode 持久化，RemoteImageView 直接订阅
  键值即时生效、切换重置展开态；仅帖子/评论长图
  生效，私聊/表格并排图/贴纸/SVG 徽章不受影响；
  resolvedSize 与 displayHeight 占位态三模式高度
  一致防滚动跳动。适配：方形遮罩保留同版三段渐变
  精修样式（文档示例渐变参数较旧），缩略遮罩拆
  thumbOverlay 小视图防类型推断超时。

## 1.3 记录（2026-12-13）

- 编辑器格式抽屉「表格」「并排图」改悬浮数量选择
  Popover（sry 文档）：点格子不再硬编码插入
  2×2/2 张，按钮上方弹原生气泡（.popover +
  presentationCompactAdaptation(.popover)，独立浮层
  不被抽屉 ScrollView 210pt 高度裁切，点空白自动
  收起）。表格行 1–10（默认 2，数据行不含表头）列
  1–6（默认 3）步进器 + 预设 2×2/3×3/4×3；并排图
  数量 2–6（默认 2）+ 预设 2/3/4 张；上次选择在抽屉
  存活期间记忆。插入模板与现有居中对齐表格/并排图
  一致（:---: 分隔行），选区改 NSString.range 动态
  计算：表格选中第一个表头「列1」、并排图选中首图
  https:// 占位链接；插入延迟 0.12 秒等 Popover
  退场，避免 dismiss 吞掉 becomeFirstResponder。
  气泡拆 PopoverStepperRow/TableInsertPopover/
  SideBySideImagePopover 独立小视图，accent 参数传入，
  背景/前景色显式 Color 防类型推断歧义（防踩坑规范）。
- 版本 1.3（build 4），本版只构建不发 Release。
- 沙箱验证不了真机 Popover 展示与键盘拉起，未真机
  测过，以真机为准。

## 1.4 记录（2026-12-13）

- 统一私信同款液态玻璃返回按钮（sry 文档）：
  ChromeViews 新增公共 GlassBackButtonModifier /
  glassBackButton()（40x40 圆形玻璃返回键
  .glassCapsule(radius: 20) + chevron.left 16pt
  semibold，隐藏系统蓝色返回键，
  SwipeBackEnabler 保留边缘右滑返回）。应用到
  19 个仍用系统返回的二级页面：通知列表
  （NoticeListView）、抽奖/邀请等网页页
  （SiteWebPageView）、屏蔽、收藏、关注/粉丝、
  邮箱、邮件详情、图床、账号、表情包、通知提醒、
  鸡腿明细、星辰明细、主题帖/评论
  （MyContentListView）、顶底栏设置、布局大小、
  板块管理、悬浮按钮设置、今日进度
  （LevelProgressView，保留底栏）；EditProfileView
  一并改用公共修饰符，补齐此前漏挂的
  SwipeBackEnabler、图标字号统一 16pt。右侧
  Toolbar（通知全部已读、屏蔽/邮箱操作、编辑资料
  保存）与 topBarLeading 玻璃返回互不冲突，
  页面标题保留。ChatView/PostDetailView/
  UserProfileView 原有自定义顶栏不变。
- 版本 1.4（build 5），本版只构建不发 Release。
- 沙箱验证不了真机手势与玻璃效果，未真机测过，
  以真机为准。

## 1.5 记录（2026-12-13）

- 帖子与评论单回车换行渲染修复（sry 文档）：
  服务端 markdown-it breaks:true 输出 <br>，
  网页正常但 App 多行黏一行。根因一：
  RichTextStyle.attributed 用默认 .full 解析
  Markdown，单换行被合并为空格、段落元数据被
  UITextView 忽略；改为
  .inlineOnlyPreservingWhitespace 保留全部 \n
  与行内样式（加粗/斜体/删除线/行内代码/链接），
  块级结构已由 Parsing 预拆 ContentBlock 不受
  影响。根因二：inlineText 的 TextNode
  getWholeText 保留 <br> 后的 HTML 源码折行，
  拼成双空行；改为源码折行折为空格、仅 <br>
  产生真换行，并清理换行两侧空格。共用链路
  正文/评论/楼中楼/引用/折叠/Callout/签名/
  介绍/私信一并受益；rawCodeText 代码块原样
  拼接不受影响。构造样本自查：<br>\n 得单
  换行无空行、双 <br> 得空行分段、源码折行
  折空格、换行两侧空格清除。
- 顶栏液态修复（sry 文档）：categoryBar 外层
  .opacity 合成组破坏 UIGlassEffect 折射采样、
  顶栏被压成灰白实底而底栏正常；删 .opacity
  改纯位移隐藏（完全隐藏多移 120pt 出屏），
  玻璃改挂外层普通 ZStack、ScrollView 只做
  胶囊裁切，refreshBanner 动画缩窄到胶囊本身
  不再包裹 categoryBar。
- 顶/底栏玻璃样式拆分独立设置：新增
  set.chrome.topStyle / bottomStyle，空值回退
  旧统一键 set.chrome.style 迁移不丢旧选择；
  chromeGlassCapsule 按 slot 取样式，设置页
  拆顶栏/底栏两组分段选择，预览卡同步；
  高度/缩回/着色/描边设置不变，恢复默认
  两栏一并重置。
- 页面背景底色自定义：我的→背景底色，
  8 个预设（随系统/纯白/护眼米纸/浅雾灰/
  浅冰蓝/淡豆沙绿/暗夜深灰/纯黑）+ 系统
  取色器，set.pageBgHex 持久化，空=随系统
  日夜切换；首页/详情/历史/搜索/消息/私聊/
  用户主页/我的/今日进度接入。适配：我的与
  私聊默认分组灰底在未自定义时保持原样，
  自定义后才覆盖，避免默认外观突变。
- 版本 1.5（build 6），本版只构建不发 Release。
- 沙箱验证不了真机渲染与玻璃折射，未真机
  测过，以真机为准。

## 1.6 记录（2026-12-13）

- 顶栏选中胶囊平滑滑动（sry 文档，参考
  zhihu-minus-minus 录屏效果）：categoryBar
  选中 pill 改条件渲染 Capsule +
  matchedGeometryEffect(categoryPill)，点选与
  左右滑板块时胶囊在板块间平滑滑移；顶栏包
  ScrollViewReader，选中变化自动 scrollTo
  居中。统一弹簧 response 0.30 / damping 0.82。
- 底栏 Tab 选中胶囊平滑滑动：tabButton 选中
  背景改 Capsule + matchedGeometryEffect
  (bottomTabPill)，切换动画统一同一弹簧；
  缩回时胶囊透明度随进度淡出，缩回小胶囊
  手动点展开不受影响。
- 首页板块左右滑动：HomeViewModel 升级为按
  Category 独立缓存 CategoryFeedState（帖子/
  置顶/页码/排序/加载态各自独立，每板块在途
  任务与 token 防旧请求覆盖），HomeView 改
  TabView page 分页、每页 CategoryFeedPage
  独立滚动/下拉刷新/顶底栏追踪
  (home-<板块>)；已访板块秒切保留数据与滚动
  位置，未访板块骨架屏（6 张灰卡脉冲）再出
  列表；点顶栏驱动分页滑动。置顶轮播仅当前
  板块自动播放。切排序当前板块立即重拉、其余
  板块滑入时因 loadedSort 不一致自动刷新；
  板块排序/隐藏联动分页顺序，隐藏当前板块
  切回第一个可见。适配：切号/退出整表缓存
  失效（generation 代次，旧账号请求晚到不
  回写）并按新账号重拉当前板块；悬浮按钮抽
  独立小视图、刷新改 scrollTopTick 驱动当前
  页滚回顶部；骨架卡补 Spacer 防宽度收缩。
- 版本 1.6（build 7），本版只构建不发 Release。
- 沙箱验证不了真机手势与动画，未真机测过，
  以真机为准。

## 1.7 记录（2026-12-13）

- 底栏切换防整屏下移（sry 文档）：tab 无动画
  切换（withTransaction disablesAnimations）+
  tabPage .transaction 隔断动画穿透，独立
  indicatorTab 驱动底栏选中胶囊 matchedGeometry
  平滑滑移，页面本体秒切、导航栏与安全区不再
  被弹簧往下拉。
- 底栏按压液态放大透镜 + 横向扫选：tabRow
  DragGesture(minimumDistance: 0) 按住时选中
  胶囊放大外溢（图标 1.08×、透镜 1.14/1.24×），
  TabPressedGlassLens 高透交互液态玻璃
  （iOS 26 clear + isInteractive，iOS 17–18
  降级超薄毛玻璃）+ 亮白镜面边 + 淡青紫棱镜
  边 + 轻震动；横向拖动在 5 Tab 间实时扫选，
  松手回落并提交切换。缩回小胶囊态不响应扫选，
  仍点按手动展开。
- 液态样式 4→8 款：新增液态晶透（clear +
  亮白镜面渐变边 + 轻投影）、液态柔雾（雾面
  着色保底）、液态炫彩边（clear + 青蓝淡紫
  棱镜渐变边）、液态烟熏（深灰半透着色保底）；
  ChromeGlassBackground 统一 6 种液态变体着色，
  降级毛玻璃按样式分档。设置页顶/底栏样式由
  分段器改 2 列样式卡片网格（图标+标题+质感
  说明），顶/底独立设置与旧统一键迁移不变。
- 背景底色预设 8→16 色：新增苹果浅灰、羊皮
  暖黄、晴空淡蓝、薄荷轻绿、樱花淡粉、熏衣草
  紫、炭黑墨灰、午夜深蓝，设置页改 4 列色板
  网格，深色预设选中勾改白色保对比。
- 实时预览顶部悬浮吸顶：顶栏与底栏外观、背景
  底色两页预览卡移出 List，safeAreaInset 固定
  导航栏正下方（ultraThinMaterial 底 + 分隔线），
  附收起/展开按钮，滑到底部调参实时可见。
  适配：两页共用 StickyPreviewContainer 小视图
  防类型推断超时；透镜交互标志透传
  ChromeGlassBackground interactive 参数。
- 版本 1.7（build 8），本版只构建不发 Release。
- 沙箱验证不了真机手势与玻璃效果，未真机
  测过，以真机为准。

## 1.8 记录（2026-12-13）

- 底栏图标垂直居中偏移修复（sry 文档）：
  tabRow 的 GeometryReader 默认 topLeading 对齐，
  tabButton 高 height-8 导致图标与选中胶囊
  整体偏上 4pt；HStack 补
  .frame(width:height:alignment:.center)
  撑满居中，展开态上下各 4pt、按压透镜
  对称外溢、底栏高度 52–80 调节始终居中。
- 版本 1.8（build 9），本版只构建不发 Release。
- 沙箱验证不了真机视觉，未真机测过，
  以真机为准。

## 1.9 记录（2026-12-13）

- 搜索历史固定间距流式布局（sry 文档）：
  SearchTagFlowLayout（Layout 协议）替代
  LazyVGrid 自适应列，胶囊按文字宽度紧贴
  排布，水平/垂直间隙固定 8pt，行满折行，
  超长词截断在屏宽内不越界。
- 热榜改「实时 / 日 / 周」（sry 文档）：
  去掉无独立端点的月榜，对接
  api.bimg.eu.org hot/daily/weekly.json，
  默认实时，日失败回退实时，接口不可用
  兜底首页浏览量排序，不带登录 Cookie；
  分段选择器宽度 186→156。
- 版本 1.9（build 10），本版只构建不发
  Release。沙箱验证不了热榜接口真实数据
  与真机布局，未真机测过，以真机为准。

## 1.0 记录（2026-12-13，版本重置重新发行）

- 应 sry 要求删除全部旧发行版本
  （v1.1.39 / v1.0 / v1.1 / v1.9 及其 tag），
  版本重置为 1.0（build 1）重新发行；
  本文件此前各版本记录为开发历史，保留不删，
  不代表仍有对应 Release。
- 搜索结果按发布时间倒序（sry 文档）：
  PostRepository.search 返回前按帖子 id
  降序排序，id 随发帖顺序严格递增，
  等价于最新帖置顶，不改服务端请求参数。
- README.md 重写：功能清单按当前真实实现，
  安装/构建/许可证/免责如实说明。
- 沙箱验证不了真机渲染与搜索真实数据，
  未真机测过，以真机为准。

## 1.1 记录（2026-12-13，版本重置后）

- HTML 解析全量补齐（sry 文档）：inlineText 新增
  删除线/加粗/斜体转回 Markdown 标记、下划线
  <u> 与高亮 <mark> 保留标签由 RichTextStyle
  还原下划线/浅黄底色、<kbd> 按行内代码、
  上下标转 Unicode、行内 style 映射、行内代码
  含反引号升级双反引号；有序列表序号（尊重
  start）、任务列表 ☑/☐；表格单元格改
  inlineText 保留行内格式、竖线转全角。
  适配：<u>/<mark> 提取跳过行内代码内同名
  标签并按出现序号回填，防代码示例误解析与
  同名片段标错；SelectableRichText 补
  backgroundColor 映射。
- 悬浮精致回复页（sry 文档）：回复某楼引用
  前缀改 hiddenPrefix 隐藏传递，输入框空白、
  预览/发送拼 effectiveContent，canSend 与
  放弃确认只看用户输入；回复/编辑评论改悬浮
  毛玻璃卡片 + 独立悬浮液态玻璃工具栏，
  presentationBackground(.clear) 透出底层，
  点空白关闭；发帖/编辑主题帖保持全屏。
  适配：主楼回复 expandFormats 保持原 true；
  工具栏 embedded 模式免双层背景；抽屉/表情
  展开时卡片收矮防溢出；编辑评论占位文案
  区分。
- 消息「全部已读」液态玻璃化（sry 文档）：
  NoticeListView 右上角改 glassCapsule 胶囊
  按钮，与左侧玻璃返回按钮统一。
- 底栏贴底位置优化（sry 文档）：全面屏底栏
  距物理底边固定 21pt（小白条上方 8pt）、
  非全面屏 12pt，ignoresSafeArea 仅作用底栏
  自身；签到提示同步下移（全面屏默认距安全区
  底 76pt，随底栏高度/机型适配）。适配：列表
  底部留白、首页悬浮按钮、我的页 toast 按
  bottomBarDownShift（全面屏下移 23）同步，
  与底栏相对间距不变、最后一行不被遮挡；
  缩回小胶囊/按压透镜/高度调节同容器贴底。
- 底栏真正贴底修复（sry 文档，同版重建）：
  ignoresSafeArea 挂固定高度 tabBar 未生效，
  底栏实际停在安全区 34 + inset 21 = 55pt；
  改全高 VStack + Spacer 包裹、ignoresSafeArea
  挂贪婪容器，下边缘距物理底边 21pt（全面屏，
  小白条上方 8pt）/ 12pt（非全面屏），保持 21
  不做可选微调。Spacer 不拦截上方触控；缩回
  小胶囊/按压透镜/进详情隐藏同容器；签到
  Toast 与列表留白公式本就按目标位置计算，
  无需改动、相对间距恢复设计值。
- 悬浮回复页三项修复与评论楼层栏精简
  （sry 文档，同版重建）：编辑/预览分段胶囊
  与回复上下文胶囊提高对比度，悬浮卡片改
  regularMaterial + 提亮层；删除输入框占位
  文字；格式抽屉在 embedded 模式下提升为
  floatingBottomToolbarArea 独立悬浮卡片
  （固定高 210 防折叠），补 showFormatDrawer
  动画，与表情/键盘互斥不变。评论楼层移除
  分享按钮与三点菜单及分享弹窗，只保留
  关注/屏蔽与楼层号；适配：自己评论保留
  铅笔按钮，重新编辑入口不丢。
- 评论楼层内容间距优化（sry 文档，同版
  重建）：CommentRow VStack 间距 8→10，
  头像栏下方首个内容项补 padding top 4，
  头像栏↔正文/回复对象合计 14pt，正文↔
  签名、正文/签名↔操作栏 10pt，楼层上下
  内边距不变。
- 主页帖子瀑布流无感自动加载（sry 文档，
  同版重建）：他人/自己主页主题帖与评论、
  我的主题帖/评论、收藏移除「加载更多」
  按钮，倒数第 3 条 onAppear 预加载 + 底部
  透明哨兵兜底，加载中转圈、分页出错暂停
  自动触发只留重试、末页「没有更多了」；
  防重入靠既有 loading 锁与 seen 去重。
  适配：主页行平铺进外层 LazyVStack（与
  首页列表同一模式），不用文档的嵌套懒栈，
  防内层整段实现 onAppear 全触发连环翻页，
  原间距由 padding 复原；收藏/我的列表
  首屏错误行补重试、下拉刷新清旧错误。
  鸡腿流水/星辰记录不在文档范围，保持按钮。
- 表格单元格 Markdown 渲染修复（sry 文档，
  同版重建）：MarkdownTableBlockView 单元格
  改 RichTextStyle.attributed 富文本渲染，
  删除线/加粗/斜体/行内代码/下划线/高亮/
  链接不再原样输出符号。
- 回复楼层改底部停靠回复栏（sry 文档，同版
  重建）：点评论「回复」不再弹大窗口，底部
  停靠栏显示回复对象行（回复 #N @作者 + 圆形
  × 清除切回回复主帖）、隐藏前缀不进输入框、
  眼睛图标原地预览拼接前缀、精简工具栏
  （传图/链接/表情/粗体/预览/展开/收键盘）
  与胶囊发送，发送拼隐藏前缀形成楼中楼，
  失败保留草稿与回复对象。适配：展开大编辑器
  入口在展开态工具栏保留，带入草稿、回复对象
  与隐藏前缀，发送后清除，不丢楼中楼关系。
- 官方表情包接入（sry 文档，同版重建）：
  OfficialStickerStore 经已登录 HTTPClient
  读发帖页 HTML 与站内编辑器脚本，动态提取
  /static/image/sticker/ 路径分组缓存 7 天，
  不硬编码文件名；StickerPickerPanel 官方
  表情 + 常用 Emoji 共享面板用于停靠回复栏、
  悬浮回复页与发帖页，与键盘互斥，点选插入
  ![name](url)；拉取失败保留旧缓存、无缓存
  显示错误与重新加载。适配：面板内贴纸图关
  自身点按预览，点选归外层按钮。
- 悬浮回复页点击穿透修复（sry 文档，同版
  重建）：floatingBottomToolbarArea 整体加
  contentShape + 空 onTapGesture 拦截，点 + /
  表情及工具栏缝隙不再穿透底层暗幕误关闭。
- 官方表情包内置精确清单（sry 文档，同版
  重建）：动态抓取发帖页因编辑器分块加载
  抓不到贴纸路径，替换为内置官方静态清单
  AC娘 54 / 洋葱头 22 / 小黄鸡 32 共 108 张，
  删除 OfficialStickerStore 动态拉取与缓存；
  StickerPickerPanel 重构为 8 列紧凑网格
  （高 236）+ 底部橙色分组切换栏（选中淡橙
  底 + 橙描边 + 橙字，末尾 Emoji 兜底），
  停靠回复栏/悬浮回复/发帖三处共用，与键盘
  互斥、点选插入不变，GIF 走现有图片链路；
  停靠栏展开态表情按钮面板打开时切键盘
  图标，点击直接切回键盘。适配：面板内贴纸
  图保留关自身点按预览，网格/分组栏拆小
  视图防类型推断超时。
- 版本 1.1（build 2），本版只构建不发
  Release，v1.0 发行版不动。沙箱验证不了
  真机渲染与手势，未真机测过，以真机为准。

## 1.2 记录（2026-12-13，版本重置后）

- 帖子列表字体/头像/间距微调（sry 文档）：
  PostRow 标题 16.5pt Medium → 16pt Regular
  + lineSpacing 2.5，头像 44→38pt（dense
  ×0.88），头像↔文字间距 10→12pt，标题↔
  元信息间距 4→6pt，元信息字号 13→12.5pt
  （图标 11.5pt），单行上下内边距 10→12pt
  （dense 8→9pt）；顶栏液态玻璃胶囊与右下
  角悬浮按钮不动，布局大小滑杆缩放、已读
  变灰、等级徽章、置顶轮播行不变。
- 相对时间统一中文（sry 文档）：保留函数名
  englishRelative，输出统一为刚刚/X分钟前/
  X小时前/X天前/X个月前/X年前，服务端英文
  相对时间（15s ago / 2days ago / just now
  等）一并转中文，覆盖列表/热榜/搜索/详情/
  评论/通知/私信全部调用处。适配：PostRow 与
  置顶轮播行展示时对 timeText 再过一遍转换，
  历史/收藏缓存里旧版英文时间不残留；布局
  大小预览示例文案同步中文化；yyyy-MM-dd
  解析保留取前 19 位兼容尾随文本。
- 相对时间改回英文（sry 2026-12-13 指令，
  推翻上一条中文相对时间）：恢复 just now /
  31min ago / 2h ago / 3d ago 原格式，全站
  调用处一致，列表字体/头像/间距微调保留；
  历史/收藏缓存里的中文相对时间展示时转回
  英文不残留，布局大小预览示例文案同步
  改回英文。
- 编辑器预览 Tabs 修复（sry 文档）：
  MarkdownRender.blocks 收集 :::: tabs 全部
  tab-item 成 .tabs 胶囊标签，与详情一致，
  不再误渲染为折叠块；标签内递归解析，
  inCodeFence/nestedDepth 防内嵌 details/
  代码块里的 ::: 截断，独立 ::: details
  不受影响；编辑器/停靠回复预览统一生效。
- 并排图可视化上传（sry 文档）：格式抽屉
  「并排图」改 SideBySideImageComposerSheet，
  选数量 2~6（增减保留已传图与标题）→逐格
  PhotosPicker 直传 NodeImage（进度/失败
  重试复用已选数据/替换/删除）+自定义标题
  与显示标题开关→确定写入居中表格 Markdown，
  保留「仅插模板」快捷路径；未授权先弹
  NodeImageAuthSheet。适配：标题竖线转全角
  （预览表格按 | 切分，\\| 会拆列）、方括号
  去除防 alt 截断；显式 Color。
- 版本 1.2（build 3），本版只构建不发
  Release，v1.0/v1.1 发行版不动。沙箱验证
  不了真机视觉，未真机测过，以真机为准。

## 1.3 记录（2026-12-13，版本重置后）

- 关键词屏蔽帖子（sry 文档）：视图层实时
  过滤不破坏 HomeViewModel 缓存，增删/开关
  立即生效、删词即恢复；标题不区分大小写
  包含匹配，批量输入支持逗号/中文逗号/
  顿号/换行分隔并大小写无关去重；独立存储
  键 set.blockedKeywords* 与通知关键词
  set.keywords 隔离。我的→关键词屏蔽管理页
  （总开关、同时过滤置顶帖默认关、同时过滤
  搜索与热榜默认开、添加/左滑删除/全部清空），
  屏蔽页顶栏快捷入口。首页各板块列表与置顶
  轮播过滤；过滤后可见少于 12 条自动补拉
  下一页防滚动卡死。搜索热榜与搜索结果按
  开关过滤。适配：自动补页仅当前板块触发
  （相邻预加载页不后台连环请求）、出错停补
  防失败死循环、失败不推进 page；热榜/搜索
  结果全被屏蔽时显示提示文案；搜索过滤抽
  计算属性防 ViewBuilder 类型推断负担。
- 版本 1.3（build 4），本版只构建不发
  Release，v1.0/v1.1/v1.2 发行版不动。沙箱
  验证不了真机过滤效果，未真机测过，
  以真机为准。

## 1.4 记录（2026-12-14，版本重置后）

- Markdown 表格截断与右侧显示不完整修复
  （sry 文档）：单元格 Text 加 lineLimit(nil)
  与 fixedSize(horizontal: false, vertical: true)
  永不省略多行完整显示；2–4 列纯文字表格
  用 TableRowLayout（Layout 协议）按内容视觉
  宽度权重自适应铺满屏宽（保底 52pt），首列
  窄标签不再占冗余空间、末列不被裁切；
  2–3 列含并排图表格等宽铺满（保底 80pt）；
  5 列及以上或 4 列及以上含图走横向滚动并
  显示滚动条，按列内容动态算宽 68–156pt
  （含图 140pt）。单元格富文本渲染（删除线/
  加粗/斜体/行内代码/下划线/高亮/链接）与
  并排图长图折叠保留，详情/预览共用同一
  MarkdownTableBlockView。
- 页面背景新增「柔和白」预设 #F8F8FA
  （sry 文档，纯白与浅雾灰之间），旧选择
  不丢；新增管理记录（我的→管理记录，
  GET /api/admin/ruling/page-N 原生列表，
  下拉刷新、无限滚动最多 100 页、本页
  关键词筛选、跳用户主页/原帖、网页版
  /ruling 兜底、未登录引导不触发 500；
  request 嵌套 JSON 字符串/字典两种解析
  容错，失败显示真实错误，不伪造记录）。
- 管理记录字段解析修复与精致列表卡片
  （sry 替代文档，取代上一版官网四列表格
  与顶部/底部分页器）：按真实字段
  target_member_id/target_member_name/
  admin_member_name/post_id/floor_index
  解析，request 嵌套 JSON 拆解为结构化
  语义动作（鸡腿/星辰/标题/移版块/阅读
  权限/锁定/推荐/隐藏/置顶/禁言）；页面
  改三层卡片列表（头像用户名+对象标签+
  #ID/时间、理由引用条+语义配色动作胶囊
  流式换行、管理员+查看关联帖子），保留
  下拉刷新、滚动加载更多（上限 100 页）、
  本页筛选、跳用户主页/帖子评论、网页版
  兜底与未登录提示。适配：翻页失败已有
  记录时补错误行重试、筛选无结果补提示行，
  卡片顶/底栏拆小视图防类型推断超时。
- 「违规禁止」等标签警示色分级与排序
  （sry 替代文档）：骗子红底白字、违规/
  禁止/禁言/封禁红字浅红底并排序置前，
  服主/管理/版主与普通标签保持粉色，
  退休灰色；楼主/等级徽章橙色、Lv0 红色
  不变。标签位置保持/恢复在等级天数后面
  同排（详情楼主与评论头部不再独立一排，
  与管理/版主同位置；评论作者名限单行
  防挤压）。
- 版本 1.4（build 5），本版只构建不发
  Release，v1.0/v1.1/v1.2/v1.3 发行版不动。
  沙箱验证不了真机表格布局与管理记录
  接口真实数据，未真机测过，以真机为准。

## 1.5 记录（2026-12-14）

- 全量特殊标签语义配色与排序（sry 文档，管理
  记录卡片 1.4 已做，本版只补标签增量，不重做
  卡片）：骗子红底白字，违规禁止/临时禁言/
  封禁红字浅红底，已停用/退休灰色，服主/管理/
  版主粉色，侦探靛蓝，Dev 蓝色，交易中介青绿，
  活跃/博主/频道主橙色，商家/自定义标签品红
  兜底；排序高危置前（骗子→违规类→停用→
  管理类→中介/侦探/Dev→其余）。位置保持等级
  天数后面同排，楼主/等级徽章橙色、Lv0 红色
  不变。
- Tabs 选项卡图片预加载（sry 文档）：打开帖子
  即后台预加载未选中 Tab 全部图片（递归含嵌套
  tabs 与折叠/Callout/表格文本 Markdown 图，
  maxPixel 2400 与正文一致命中同一缓存），
  RemoteImageView 切 Tab 同步查内存缓存首帧
  出图；内存缓存 64MB 上限自动淘汰。
- 列表头像提速（sry 文档）：AvatarView 首帧
  同步读内存缓存不闪默认人像；头像独立 12
  并发通道、正文大图 8 并发互不阻塞；磁盘
  读取与解码移出 ImageLoader actor 并行；
  预取上限 24 条、前 12 高优其余低优，首页
  首屏预取收敛前 20 条；404/403/410 立即切
  下一候选不白等重试；avatarCandidates 优先
  页面真实 src、/avatar/{uid}.png 兜底。双缓存/
  默认 SVG 渲染缓存/失败不缓存重现重试不变。
- 帖子列表与头像同步同出（sry 文档，同版叠加）：
  HomeVM.load 推给 UI 前预热置顶+首屏前 12 条
  头像进内存缓存（0.55s 硬超时，超时放行不卡
  列表、下载后台继续补齐），翻页追加预热前
  8 条（0.25s）；头像专用 12 并发 URLSession
  突破 shared 单域名 6 路限制；首屏后条目后台
  预取改由 load 统一触发，修复刷新/切排序条数
  不变时原 onChange of count 预取不触发，并删
  除该冗余 onChange。预热后复查 generation/
  token/取消，竞态不串数据；双缓存逻辑不变。
- ANSI 终端等比例缩放修复（sry 文档修正版，
  同版叠加）：ANSITerminalView 统一基准字号
  11.5pt + fixedSize 永不折行，废弃硬算字号
  公式；「适应」模式主布局流只放 Color.clear
  占位（maxWidth .infinity + 缩放后高度）锁定
  容器宽，未折行文本放 overlay 内 GeometryReader
  实测真实宽高，scale=min(1,可用宽/实测宽)
  以 topLeading 等比例缩放并 clipped，根治
  上一版首帧未折行文本撑宽整页的布局回环；
  右上角「放大/适应」切换保留，放大为 1:1
  横向滚动。深色终端盒与 ANSI 颜色不变，
  Magic Tabs 内与编辑器预览 ANSI 共用同一
  视图不回归。
- 表情/图片缺失修复与红标跳管理记录（sry 文档，
  同版叠加）：Parsing 补 picture/video/source
  分支（video 优先封面、无封面保留可点击链接，
  不自动播放），段落内嵌与文末兜底同步补齐；
  imgSrc 放宽（保留真实 data:image/ 内联图、
  仅文件名本身为占位图才忽略、补 data-url），
  站内头像判定收窄为 nodeseek 域 /avatar/，
  不误杀第三方图床。ImageLoader 支持 data:
  内联图本地解码、中文/空格 URL 百分比编码
  兜底，第三方图床默认不带 Referer、403/401
  时切换 Referer 有无重试（站内/NodeImage 仍
  带 Referer，Cookie 只发站内不变）；
  RemoteImageView 相对路径补斜杠。禁言/违规/
  封禁/骗子红标可点击（带 chevron，普通标签
  不跳转），详情楼主/评论（含楼中楼）与用户
  主页跳管理记录并预填用户名自动向后检索
  最多 8 页命中即停，显示检索进度与「继续
  查找」，筛选/翻页/网页版兜底保留。
- 加入天数提速、柔和白微调与字体大小自由
  调节（sry 文档，同版叠加）：进帖时楼主
  getInfo 与帖子 HTML 并发（summary.authorUID
  已知），首帧合并上屏；评论作者资料按
  楼主→#1→#2…楼层顺序去重收集，分批
  （每批 6 并发）增量回填，缓存命中先回
  一批、每批完成立即刷新 UI，不再等整页
  拉完；等级/天数/标签 7 天缓存与失败下次
  再试不变，不伪造 Lv0。背景底色「柔和白」
  #F8F8FA→#F5F4F0（微暖低眩光），已选旧色
  启动时自动迁移。字体大小由四档 Menu 改为
  二级页连续滑杆 85%–135%（步进 1%）+
  快捷档位（偏小/标准/偏大/特大）+ 标题/
  正文/评论实时预览 + 一键默认，入口行显示
  当前百分比；baseFontSize 改按 fontScale
  连续计算，全项目 settings.font 自动生效，
  与布局大小叠加；旧四档（14/16/18/20pt）
  一次性迁移为 87.5%/100%/112.5%/125%。
- 动图/video 表情直接内联播放（sry 文档，
  同版叠加）：ContentBlock 新增 .video，
  Parsing addVideo 直接产出 .video 块（src/
  data-src/<source>、poster 存 text、声明
  宽高、webm/sticker/emoji/loop 无 controls/
  小尺寸判定表情类），替代「▶ 查看动图 /
  视频」文字链接与封面图占位；段落内嵌
  video 原已扫描，另补引用/列表/链接包裹
  video 内联播放，折叠/Callout 内 video
  编码封面图或可点击链接不丢失不外泄。
  InlineVideoView 用透明轻量 WKWebView
  原生播放 webm（含透明通道）/mp4，
  autoplay loop muted playsinline 静音循环
  不出声，isUserInteractionEnabled=false
  不吞列表滑动，loadedmetadata 回报真实
  宽高比自适应（表情约 112–120pt、大视频
  宽自适应高封顶 280pt，声明尺寸同样封顶），
  中文/空格 URL 编码兜底；拆除时停播摘源
  并移除消息处理器防离屏/切页泄漏。PDF
  导出 video 只印封面图、无封面印链接，
  媒体地址不再当图片收集。
- 刷新提速、历史标题同步与最后编辑时间
  （sry 文档，同版叠加）：首页仅冷启动空
  列表首次加载阻塞预热首屏头像（0.55s，
  文字头像同帧同出保留），已有列表下拉
  刷新/切排序/翻页不再等待预热、立刻上屏
  收转圈，未命中头像后台预取；帖子内下拉
  刷新（及更多菜单刷新/抽奖保存重载）不再
  等待楼主 getInfo，首次进帖正文回来后
  最多再等 0.35s 合并楼主资料、超时上屏
  由 scheduleMetaFill 回填。LocalStore 新增
  syncHistory 原地同步（不改变浏览顺序、
  有变化才写盘、顺带刷新收藏元信息）：
  进帖/帖子内刷新/编辑后刷新最新回复拿到
  第 1 页详情，以及首页列表刷新时，自动
  回写历史记录同 ID 帖子的最新标题与元
  数据。PostDetail/CommentItem 新增
  editedTimeText，解析 .date-updated time/
  .date-updated（兜底 __config__ 编辑时间
  字段，去 edited/编辑于前缀转英文相对
  时间），主楼与评论时间栏显示「最后编辑
  xxx ago」，未编辑不显示、不伪造；换页
  preserveMain 保留主楼编辑时间。
- 板块刷新优化与全局卡顿修复（sry 文档，
  同版叠加）：ScrollChromeController 观察
  作用域收窄——RootView/HomeView/
  CategoryFeedPage/History/Search/Messages/
  NoticeList 不再 @ObservedObject 监听
  chrome，滚动只重绘底栏叶子视图
  RootBottomBarOverlay、顶栏位移修饰器与
  悬浮按钮间距修饰器；safeAreaTop 缓存、
  0.5pt 亚像素防抖（小位移累积不丢量）、
  iOS 18+ 跳过 PreferenceKey 探针；置顶
  轮播改监听独立 isAtTop 离散状态（翻转
  才发布）。AppSettings 屏蔽词与板块顺序/
  隐藏/可见列表按 raw 键内存缓存，首页与
  搜索过滤外层一次取词传入。下拉刷新动画
  只包裹提示条、刷新期间不显底部转圈，
  refresh 状态写入合并为开始/结束各一次；
  当前板块加载完成后延迟 0.4s 静默预热
  相邻 1 个未加载/排序过期板块（不显骨架
  屏、不阻塞头像，切号/切排序/快速滑动
  失效，失败不留错误态）。PostRow 删除
  onAppear 重复头像预取 Task，改接收值
  类型 isRead、不再订阅 LocalStore。
  RichTextStyle 正则提升 static let 并加
  NSCache 解析缓存（上限 300 条，key 为
  文本+mentions 摘要）。顶底栏自动隐藏/
  收缩后手动展开、液态玻璃、板块左右滑
  缓存与关键词实时屏蔽行为不变。
- 搜索提速与空结果误显示页脚链接修复
  （sry 文档，同版叠加）：parsePostList 新增
  allowFallbackLinks，搜索页禁用全页链接
  兜底、无结果严格返回空，兜底分支亦排除
  footer/header/nav/aside 与空 .post-list
  容器，页脚「广告合作 / Premium Provider /
  商家申请规则」不再冒充搜索结果。SearchView
  新增 hasSearched 拆分未搜索（历史+热榜）/
  已搜索（加载/结果/空状态/错误重试）两态，
  空结果隐藏热榜居中提示并可清空返回热榜，
  提交自动收键盘、删光输入自动回热榜；
  60 秒搜索缓存（下拉刷新 force 跳过）、
  结果前 10 条头像后台预取。搜索解析升
  .userInitiated；WebFallback 复用常驻隐藏
  WKWebView、Cookie 未变跳同步、挂
  WKContentRuleList 屏蔽图片/媒体/字体/
  样式表（document/script 与 __config__
  不受影响，超时保持原 30 秒）。搜索排序
  仍按帖子 id 降序、热榜实时/日/周不变。
- ns:// 深链已移除（sry 要求，同版叠加）：
  外部 URL scheme 注册与跳转路由整段删除，
  版本仍 1.5 build 6；同版板块刷新/全局
  卡顿修复与搜索提速/空结果修复完整保留。
- 图床防直链 403 图片不显示修复（sry 文档，
  同版叠加）：第三方图床默认带
  Referer: https://www.nodeseek.com/ 对齐
  Safari 网页嵌入 <img>（兼容 16 图床等防
  直链图床，避免其返回 HTTP 200「403 提示
  图」污染缓存），仅已知拒跨站 Referer
  域名（微博 sinaimg.cn、B 站 hdslb.com、
  微信 qpic.cn、知乎 zhimg.com、百度
  baidu.com/bdstatic.com、pximg.net）默认
  不带，403/401 仍自动切换重试；正文图与
  头像请求补 Sec-Fetch-Dest/Mode/Site 头。
  正文图缓存键升级 v2|（image 与 cachedSync
  同步）绕过已落盘的 403 提示图污染缓存，
  无需手动清缓存；头像缓存键不变。Cookie
  只发站内不变。
- 搜索页帖子/用户切换与板块筛选（sry 文档，
  同版叠加）：顶部搜索框+右侧主题色「搜索」
  按钮、「帖子/用户」双胶囊、帖子模式横向
  板块筛选胶囊（首页可见板块顺序，选中
  主题色胶囊）。帖子搜索带服务端
  category={slug}（全部/推荐不带）与
  sortBy=postTime，429 提示「搜索过于频繁，
  请 2 秒后再试」，结果仍按帖子 id 降序、
  空结果不误抓页脚、关键词屏蔽仍生效，
  冷门板块空结果可一键切全部板块重搜。
  用户搜索走官方 GET /api/account/find/
  {encoded}（Referer /member?q=），未登录
  500 USER NOT FOUND 提示先登录，过短词
  透传服务端文案；结果行头像/用户名/等级/
  简介/主题·回复·加入，点击进用户主页。
  帖子（词|板块）与用户（词）各自独立
  60 秒缓存，切换秒出；热榜实时/日/周与
  历史流式布局保留。
- 带链接图片点击跳转修复（sry 文档，同版
  叠加）：解析层向上提取图片/picture 外层
  <a href> 写入 linkURL，过滤空值/#/javascript:
  与指向图片自身的自链（自链与普通图仍走
  全屏灯箱）；折叠/Callout/表格内编码为
  [![图片](src)](href) 不重复追加文末。
  RemoteImageView 带链接时单击走 BlocksView
  handleLink（站内帖子/主页原生跳转、/jump
  解包、外链按链接打开方式设置），长按菜单
  打开链接/查看大图/复制链接；无链接图片不
  挂菜单，灯箱/长图/表情点击不变。折叠/
  Callout、表格单元格（剥离不残留 [](url)）
  与编辑器 Markdown 预览同步支持。
- 正常帖子误判被 Cloudflare 拦截修复（sry
  文档，同版叠加）：isCloudflare 先识别
  NodeSeek 正常页面标记（temp-script/
  captured-config/nsk-body/nsk-post/
  post-content/post-list 等）直接放行，
  讨论 cloudflare/geosite:cloudflare/
  challenges.cloudflare.com/just a moment
  的帖子与评论不再误报；拦截判定收紧为
  <title> 特征（just a moment/attention
  required/请稍候）与拦截页专属 DOM/脚本
  标记（challenge-form/running/stage、
  cf-wrapper、_cf_chl_opt、challenge-
  platform 等），cloudflare/cf-ray 兜底
  仅在非正常页且状态码 403/503 时判定。
  WebFallback 新增 lastMainFrameStatus
  记录主框架真实状态码（请求开始/结束
  重置 200），两处硬编码 status: 403
  改为真实状态码，含 cloudflare 字样的
  帖子降级加载不再白等 2.5 秒必报错。
  真拦截仍走 WebFallback 等待过盾与
  登录页验证提示，登录与 Cookie 同步
  不变。
- 帖子详情与用户主页加入天数不一致修复
  （sry 文档，同版叠加）：AuthorMeta 新增
  createdAt 保存原始注册时间，AuthorMetaCache
  读取命中时（cachedMetas/metas/
  metasStreaming 三处）用 createdAt 相对当前
  时间动态重算 joinedDays（无 createdAt 时按
  缓存写入时间戳补 elapsed 天数），不增加
  网络请求、保持 0ms 首屏快填与 7 天缓存，
  跨天自动 +1 与主页一致。缓存键升级
  authorMetaCacheV1→V2 并在首次加载移除
  旧键，清掉写死的静态旧天数。用户主页
  user(uid:) 实时拉取成功后顺带回写
  AuthorMetaCache（等级/标签/注册时间），
  详情与主页保持一致；分批回填与不伪造
  Lv0 不变。
- 用户主页「评论」列表部分不显示评论内容
  修复（sry 文档，同版叠加）：
  /api/content/list-comments 混入的 #0 主楼
  空记录（floor<=0 且无正文）过滤，不再
  出现只有标题、无正文无楼层的残缺卡片；
  正文候选字段补 body/comment/excerpt，
  <img> 与 Markdown 图片清洗为 [图片]、
  剥离 HTML 标签，真实评论无文本兜底
  [无文本内容]。新增 userCommentsPage
  返回 rawCount，用户主页评论 Tab 与
  「我的 → 评论」按接口原始条数判断分页，
  整页被主楼过滤为空时自动顺延最多 3 页，
  不提前显示「没有更多了」。
- 版本 1.5（build 6），本版发布为
  v1.5 Release，已发布 v1.0–v1.4 不动。
  沙箱验证不了
  真机性能、切 Tab 出图速度、ANSI 布局、
  真实帖子图片与管理记录数据、加入天数
  回填速度、字体缩放布局、内联动图播放、
  刷新速度、最后编辑时间真实页面数据、
  滚动流畅度/板块预热、搜索真实结果与
  WebFallback 过盾、用户搜索/板块筛选
  真实接口、真实 Cloudflare 拦截页判定、
  加入天数跨天动态重算与主页回写真实数据、
  主页评论列表过滤与 rawCount 分页真实
  接口数据，未真机测过，以真机为准。

## 1.6 记录（2026-12-18，版本重置后）

- iframe 嵌入视频（Bilibili/YouTube 等）显示与播放支持
  （sry 文档，1.5 发布后新版）：ContentBlock.Kind 新增
  embed（imageURL 存规范化嵌入地址、linkURL 存还原的
  原视频观看地址、text 存平台/标题文案）；解析层
  addIframe 全路径接入（emitMixed/walk/blockquote/
  ul/ol/a/文末兜底，Tabs 递归同路），规范化补全
  https:、过滤 javascript:/about:/data:，Bilibili/
  YouTube 强制 autoplay=0 不自动出声；Bilibili 按
  bvid/aid 还原 bilibili.com/video 地址，YouTube 按
  /embed/{id} 还原 watch 地址。折叠/Callout/表格内
  iframe 编码为 [▶ 平台](原视频链接) 不漏到容器外，
  文末兜底按 embedURL/watchURL 双判重（收集正则放宽
  到 Markdown 链接）。渲染层新增 InlineEmbedVideoView
  + InlineEmbedWebView：16:9（声明尺寸比例钳制
  0.5–2.2）内联 WKWebView，loadHTMLString 以
  nodeseek.com 为 baseURL 带 Referer，allowsInline/
  PiP 开启、mediaTypesRequiringUserActionForPlayback
  全开不自动播放，播放器内 target=_blank/主框架外跳
  转交 ExternalLinkOpener，下方「打开原视频」走
  BlocksView.handleLink，离屏 dismantle 停播释放。
  WebView 仅用于嵌入播放器这一窄例外，列表/详情仍
  原生，动图内联与图片灯箱不变。长图/PDF drawBlocks
  补 .embed 分支输出 [平台] 原视频链接，图片收集排除
  嵌入地址。
- 用户主页 Readme 访客卡片/图片不显示修复（sry 文档，
  2026-12-19）：主页概况 readme 由 RichTextView 纯富
  文本改为 BlocksView(blocks: MarkdownRender.blocks)
  块级渲染，与帖子正文同一套（图片/带链接图片/标题/
  列表/引用/表格/折叠/Callout/@提及/站内帖跳转），
  不再把 ![alt](url) 退化成 alt 文字。MarkdownRender
  图片提取由 linkedOrPlainImage 单图升级为
  extractImages：按顺序提取单行全部图片
  （[![alt](img)](link)、![alt](img)、
  <a href><img src></a>、<img src>），剩余文字作段落
  在前，剥离 p/div/center/span/br 空容器标签不残留
  裸 HTML。编辑器预览共用同一提取，带链接图片单击
  跳转/长按菜单不变。
- 列表刷新与滚动时头像滞后显示优化（sry 文档，
  2026-12-19）：头像拆独立内存缓存 avatarMemory
  （500 张/24MB），与 2400px 正文大图 64MB 缓存隔离，
  看多图帖不再把列表头像挤出内存；cachedAvatarSync/
  avatar()/预取/预热/落盘回填统一走头像缓存，换头像
  invalidate 与清缓存同步清头像缓存。头像解码下限
  256→160px，同预算常驻更多头像。prefetchAvatars
  上限 24→36、前 16 高优、按 key 去重。首页前台
  reset（冷启动/下拉刷新/悬浮刷新/切排序）统一上屏前
  预热置顶+首屏前 16（冷启动 0.90s、刷新 0.65s 有界），
  翻页轻量预热新页前 10（0.25s），后台补齐整页剩余，
  静默预热相邻板块连首屏一起预取。滚动行级 task 新增
  prefetchAvatarsAhead 前置预取后方 12 行未命中头像。
  默认 SVG 头像（forceSquare）截图等待 120→40ms，
  正文 SVG 不变。头像失败不缓存、独立 12 并发通道不变。
- 用户主页评论点击跳转对应楼层修复（sry 文档，
  2026-12-20）：PostSummary 新增可选 targetFloor
  （带默认值，兼容现有构造与历史/收藏 Codable 缓存）；
  userCommentsPage 构造评论摘要时写入结构化楼层号
  （此前只拼进 timeText/rowKey）；UserProfileView
  评论/主题帖跳转与公用 postListDestination（我的
  评论）传入 initialFloor，复用详情页已有的自动翻页
  加载、楼中楼展开、滚动定位与高亮。主题帖
  targetFloor 为 nil 仍停主楼顶部，普通列表点击行为
  不变。LocalStore.recordView 入历史前清掉
  targetFloor/rowKey 瞬态字段，历史记录重开同帖不
  误跳旧楼层。
- 帖子内嵌投票 nsapp://vote?id= 显示与投票交互
  （sry 文档，2026-12-20）：此前详情只显示裸文本
  nsapp://vote?id=N、数据层只有创建投票。ContentBlock
  .Kind 新增 vote(voteID)，解析层 add() 对段落拆分
  裸文本与 Markdown 链接两种标记、前后文字保留；
  折叠/Callout 内与本地 Markdown 预览（编辑器/
  Readme）同样拆投票卡片不漏裸文本。数据层新增
  voteInfo（GET /api/vote/info/{id}，x-dynamic-sign
  签名 body 为空串）与 submitVote（POST
  /api/vote/voteforitem，{"ids":[...]} 单选也传数组，
  签名与发送同一份 sortedKeys JSON），失败抛真实
  错误不假成功。未投票前服务端不下发 count，保留
  nil 不伪造 0 票，总票数任一缺失即 nil。渲染层
  VoteCardView：标题+单选/可多选/已锁定徽标、选项
  单选多选勾选、提交按钮（未登录提示登录、防重复
  提交）、已投/锁定结果进度条+票数百分比+已选勾选、
  底栏公开/匿名与总票数、加载失败重试；切号按
  currentID 自动重拉投票状态。长按预览补注入
  SessionStore 防投票卡缺环境崩溃。创建投票既有
  流程不变。长图/PDF drawBlocks 补 .vote 输出
  [投票] nsapp://vote?id=N。
- 正文文件/特殊链接点击无响应修复（sry 文档，
  2026-12-20）：RichLink 新增 normalizedURL 统一规范化
  （补 // 协议、缺 https:// 的外站域名不再误拼到
  nodeseek.com 下、中文文件名/空格未编码补百分号编码
  且不二次编码已有 %XX），resolved 改走它；handle 入口
  同样先规范化（链接属性保留原始相对 URL，只改
  resolved 到不了点击链路），/jump?to= 解码后经规范化
  还原目标。ExternalLinkOpener 打开前统一规范化，
  presenter 退场中回退系统浏览器不丢点击。
  RichTextUIView 补 tap 兜底：短链接/特殊 URL 不触发
  UITextView 链接委托时，精确命中字符（容差校验防点
  空白误触发）派发，委托与兜底经 triggerLink 0.35s
  去重不双弹，不拦截滚动与长按选字。SiteWebView 新增
  decidePolicyFor navigationResponse：attachment 或
  无法渲染的 MIME 转交系统浏览器下载，不再白屏。
  站内帖子/@/主页原生跳转与外链打开方式设置不变。
- 帖子详情页标题支持选择复制（sry 文档，
  2026-12-20）：主楼标题由普通 SwiftUI Text 改为复用
  RichTextUIView（不可编辑可选择 UITextView），长按可
  自由划词选局部、全选复制与查询/翻译，字号缩放/
  字体设计/行距与原 settings.font(20, .bold) 一致；
  有 Lv.X/私密权限徽标时 shrinkToFit 按内容收缩、
  徽标 fixedSize 紧邻不被压缩折行，无徽标长标题撑满
  整行正常换行。翻译结果文本顺带加
  .textSelection(.enabled) 便于复制译文。
- 主题帖主楼显示楼主签名修复（sry 文档，
  2026-12-22）：此前评论楼层按「显示签名」设置展示
  作者签名，主楼正文下方始终不显示楼主签名（解析
  parseItem 已统一解析 .signature，但 PostDetail 无
  signature 字段、组装时丢弃 main.signature，主楼
  视图也未渲染）。PostDetail 新增 signature 字段；
  parseItem 保留直接子元素 .signature 查找、未命中
  兜底嵌套 .signature 节点，空白签名归 nil；组装
  PostDetail 时写入 opSignature。主楼 mainPostSection
  在抽奖卡与操作栏之间渲染签名，样式与 CommentCard
  完全一致（60pt 分割线 + 橙色 RichTextView，链接与
  @ 可点），受 settings.showSignature 控制，无签名
  不留分割线/空白，关闭开关主楼与评论同步隐藏。
  preserveMain 补保留主楼签名，分页模式切第 2 页
  不丢失。
- 版本 1.6（build 7），本版发布 v1.6（sry
  2026-12-22「发布」），已发布 v1.0–v1.5 不动。
  沙箱验证不了 Bilibili/YouTube 嵌入真实播放、
  Referer 防盗链、PiP/全屏与滚动流畅度，也验证不了
  真实主页 readme 卡片数据、真机弱网下头像同帧/滚动
  预取效果、主页评论点跳楼层定位、真实投票接口
  （读取/提交/票数下发时机）与短链接/特殊链接真机
  点击及站内附件下载转交、标题长按划词与徽标排版、
  主楼签名真实帖子显示与分页保留，未真机测过，
  以真机为准。
- 消息已读状态与一键全部已读（sry 文档，
  2026-12-22）：MessageThread 新增 lastMine/lastViewed
  （带默认值，现有构造兼容），threads() 保留末条私信
  的 mine/viewed；新增 markAllMessagesViewed()
  （POST /api/notification/message/markViewed?all=true，
  与既有 at-me/reply-to-me 全部已读同形）。消息主页
  有未读（回复/@/私信）时右上角出现液态玻璃胶囊
  「全部已读」，只对有未读的分类并发调用
  markViewed?all=true，成功分类本地清零并广播
  nsUnreadDidChange，任一失败静默刷新按服务端状态
  回滚不假清；私信未读判定除列表行红点外并入
  unread-count 的 message 总数，末条是自己发出但
  更早私信未读时入口不缺席。私信列表自己末条所在
  行副标题右侧显示「已读/未读」（对方未读仍红点
  数字）。对话页自己气泡左侧底部显示已读回执
  （未读主题色、已读灰色），新发私信初始 viewed
  =false 显示「未读」；10 秒轮询新增 viewed 翻转
  检测，对方读了未回复也刷新回执，且不重复
  markViewed/广播/滚底。
- 表格单元格链接点击无响应修复（sry 文档，
  2026-12-22）：MarkdownTableBlockView.cellView 文字
  部分由 SwiftUI Text 改走 RichTextUIView，站内
  seekly:// 伪协议链接与外链统一经 onOpenLink 原生
  路由与短链接 tap 兜底（0.35s 去重），不再交系统
  openURL 静默失败；无 onOpenLink 时回退
  ExternalLinkOpener。RichTextUIView 新增可选
  alignment 参数（默认 .natural，既有调用零侵入），
  表头传 .center 保持居中、内容行左对齐；字号
  13/13.5 与字重、颜色与原 Text 一致，字体缩放
  同走 baseFontSize。含图单元格文字链接与图片
  预览/跳转互不干扰。
- 版本 1.7（build 8），未发布。沙箱验证不了真实
  私信 viewed 下发与翻转时机、message/markViewed
  ?all=true 服务端行为、一键全部已读后冷启动保持
  与底栏角标同步，也验证不了表格单元格链接真机
  点击（站内帖子/外链/含图单元格）与表头居中、
  多行换行排版，未真机测过，以真机为准。
- 首页悬浮按钮展开项点击失效修复（sry 文档，
  2026-12-24）：长按展开「发帖」「排序」后点击
  子项只收起不执行，根因是展开子项缺
  .contentShape 点击穿透到底层关闭遮罩、且遮罩
  与 floatingButtons 无显式 zIndex。修复：遮罩
  .zIndex(1)、按钮组 .zIndex(2)；「发帖」「排序」
  各合并为整行 Button，label 挂
  .contentShape(Rectangle())，文字胶囊、圆形图标
  与 8pt 间距整行可点。改动在 feat/theme-system
  分支（1.11 发布线；main 仍停在 1.7）。
- 版本 1.12（build 13），2026-12-24 发布。
  沙箱验证不了真机点击命中（胶囊/图标边缘、间距、
  空白收起、关闭刷新按钮场景），未真机测过，
  以真机为准。
- 帖子列表刷新后相对时间停滞修复（main 提交
  777d2ab 移植至 feat/theme-system，2026-12-24）：
  PostSummary 新增 createdAt 绝对时间戳；列表解析
  优先取 <time> 的 datetime/title 属性，置顶轮播
  取接口绝对时间字段，展示时 relativeEnglish 动态
  计算英文相对时间，无时间戳回退静态文案；
  WebFallback 加载忽略本地缓存。feat 适配差异：
  置顶行与 FeedTemplates 9 个主题行模板的
  timeLabel 一并改走 createdAt（main 无此文件）。
- 版本 1.13（build 14），2026-12-24 发布。
  feat/theme-system 合并回 main 后删除该分支，
  此后只留 main 一条线。沙箱验证不了
  真机刷新后相对时间是否随绝对时间戳更新、
  各主题行模板与置顶轮播显示，未真机测过，
  以真机为准。
