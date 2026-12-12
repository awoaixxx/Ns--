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

顶栏/底栏随滚动联动收缩的交互效果参考了开源项目
**zhihu-minus-minus**（https://github.com/huamurui/zhihu-minus-minus，
GPL-3.0）的表现：同一滚动增量同步驱动顶部与底部栏、钳制范围、
反向滚动立即开始恢复。仅参考效果与思路，未复制其代码；
本项目实现为自有 SwiftUI 代码（`ScrollChromeController`）。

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
