# ZAI Agent Frontend

基于 Vue 3 的 AI 智能体聊天前端，多应用切换 + SSE 流式对话 + ChatGPT 风格渐进式 Markdown 渲染。

## 功能

- 🏠 **应用中心** — 主页卡片式切换不同 AI 应用
- 💬 **聊天室** — 左右气泡布局，流式回复，实时 Markdown 渲染
- 🧠 **Manus 思考过程** — 可折叠时间线卡片展示智能体逐步执行
- 🎨 **ChatGPT 风格渲染** — 每个 token 到达即重渲染，未闭合语法智能"假闭合"

| 页面 | 路由 | 说明 |
|------|------|------|
| 应用中心 | `/` | 卡片式应用入口 |
| AI 恋爱大师 | `/love-chat` | 纯文本 SSE + Spring AI token 拼接修复 |
| AI 超级智能体 | `/manus-chat` | JSON 帧 SSE + thought/final_answer/error 三态渲染 |

## 技术栈

| | |
|---|---|
| 框架 | Vue 3.4 + Vue Router 4 |
| 构建 | Vite 5 |
| 渲染 | marked 18 |
| 部署 | Nginx Alpine（Docker） |

## 项目结构

```
src/
├── main.js                     # 入口
├── App.vue                     # 根组件
├── router/index.js             # 路由
├── views/
│   ├── Home.vue                # 应用中心
│   ├── LoveChat.vue            # AI 恋爱大师
│   └── ManusChat.vue           # AI 超级智能体
└── components/
    └── ChatRoom.vue            # 通用聊天室（SSE + Markdown + 思考气泡）
```

## 本地开发

### 前置条件

- Node.js ≥ 18
- 后端 SSE 服务可访问（默认 `http://localhost:8123`）

### 启动

```bash
npm install
npm run dev     # → http://localhost:5173
```

Vite 已配置代理：`/api` → `http://localhost:8123`

### 构建

```bash
npm run build     # 产出 dist/
npm run preview   # 本地预览
```

## Docker 部署

```bash
# 构建镜像
docker build -t zai-frontend:latest .

# 运行 — BACKEND_URL 指向你的后端服务
docker run -d -p 80:80 \
  -e BACKEND_URL=http://your-backend-host:8123 \
  zai-frontend:latest
```

### 环境变量

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `BACKEND_URL` | `http://zai-backend:8123` | Nginx `/api` 反代目标 |

### docker-compose 联调

```bash
docker compose up -d --build
```

> docker-compose.yml 中 `backend` 服务的 `build.context` 默认指向 `../ZAI-agent-backend`，按实际后端项目位置调整。

## 后端接口契约

### AI 恋爱大师 — 纯文本 SSE

```
GET /api/ai/love_app/chat/sse?message={text}&chatId={id}
Content-Type: text/event-stream
```

每个 token 一帧，换行符作为**空 `data:` 帧**发送。前端自动把空帧转成 `\n` 拼接。

### AI 超级智能体 — JSON 帧 SSE

```
GET /api/ai/manus/chat?message={text}&chatId={id}
Content-Type: text/event-stream
```

每帧为 `{ "type": "...", "content": "..." }`，type 取值：

| type | 前端渲染 |
|------|---------|
| `thought` | 💭 可折叠思考卡片（黄色渐变 + Step 徽章） |
| `final_answer` | 🤖 主 AI 回复气泡，Markdown 渲染 |
| `error` | ⚠️ 独立红色错误气泡 |

## 核心实现

### SSE 流式处理

用 `fetch` + `ReadableStream` 手动读取，避免 EventSource 自动重连坑：

```js
const response = await fetch(url, { signal: abortController.signal })
const reader = response.body.getReader()
const decoder = new TextDecoder('utf-8')
// consumeChunk 逐行解析 data: 帧
```

两种接口格式统一处理：

- Spring AI 空帧 `data:` → 当 `\n` 拼接
- JSON 帧 `{"type":"...","content":"..."}` → 按 type 分发渲染

### ChatGPT 风格 Markdown 渲染

三层叠加，每来一个 token 对完整 content 重跑一遍：

```
safeMarkdownParse(content, finalize)
  ↓
fixMarkdownBrokenByStream()       ← 修 Spring AI 拆坏的粗体/列表
  ↓                                  **...\n...** → **......**
closeOpenMarkdownSyntax()         ← 未闭合语法"假闭合"
  ↓                                  奇数个 ** → 末尾补 **
marked.parse()                    ← 正常 parse
```

流结束后 `finalize=true` 再 parse 一次（此时语法完全闭合，去掉假闭合尾巴）。

### 思考卡片样式

Manus `thought` 帧渲染为可折叠时间线卡片：

- 黄色渐变背景 + Step 徽章
- 默认展开，流结束后自动折叠
- 点击 header 手动展开/收起

## 许可证

MIT
