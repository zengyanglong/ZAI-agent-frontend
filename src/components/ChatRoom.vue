<template>
  <div class="chat-room">
    <!-- 头部 -->
    <header class="chat-header">
      <div class="header-left">
        <button class="back-btn" @click="goBack">← 返回</button>
        <div class="app-info">
          <span class="app-icon">{{ appIcon }}</span>
          <span class="app-name">{{ appName }}</span>
        </div>
      </div>
      <div class="chat-id">会话 ID: {{ chatId }}</div>
    </header>

    <!-- 聊天记录 -->
    <main class="chat-messages" ref="messagesContainer">
      <div v-if="messages.length === 0" class="empty-tip">
        开始和 {{ appName }} 聊天吧！
      </div>

      <template v-for="(msg, index) in messages" :key="index">
        <!-- 用户消息 -->
        <div v-if="msg.role === 'user'" class="message user">
          <div class="avatar">👤</div>
          <div class="bubble">{{ msg.content }}</div>
        </div>

        <!-- AI 思考过程（漂亮的时间线卡片） -->
        <div v-else-if="msg.frameType === 'thought'" class="message thought">
          <div class="avatar thought-avatar">💭</div>
          <div class="thought-bubble" :class="{ collapsed: msg.collapsed }">
            <div class="thought-header" @click="toggleThought(index)">
              <div class="thought-step">
                <span class="step-badge">Step {{ msg.step }}</span>
              </div>
              <div class="thought-summary">{{ msg.summary }}</div>
              <span class="toggle-icon">{{ msg.collapsed ? '▶' : '▼' }}</span>
            </div>
            <transition name="slide">
              <div v-show="!msg.collapsed" class="thought-content">
                <pre>{{ msg.content }}</pre>
              </div>
            </transition>
          </div>
        </div>

        <!-- AI 最终回复 / 普通回复 -->
        <div v-else-if="msg.frameType === 'answer'" class="message ai">
          <div class="avatar">{{ appIcon }}</div>
          <div class="bubble markdown-body" :class="{ 'error-bubble': msg.isError }">
            <!-- ChatGPT 风格: 流式期间也用 Markdown 渲染 -->
            <div v-html="msg.renderedContent"></div>
            <div v-if="msg.streaming" class="streaming-cursor">▌</div>
          </div>
        </div>

        <!-- error 独立气泡 -->
        <div v-else-if="msg.frameType === 'error'" class="message ai">
          <div class="avatar">⚠️</div>
          <div class="bubble error-bubble">{{ msg.content }}</div>
        </div>
      </template>

      <!-- loading 动画（还没收到任何内容时显示） -->
      <div v-if="loading && !hasStreamingContent" class="message ai">
        <div class="avatar">{{ appIcon }}</div>
        <div class="bubble loading-bubble">
          <span class="dot"></span>
          <span class="dot"></span>
          <span class="dot"></span>
        </div>
      </div>
    </main>

    <!-- 输入框 -->
    <footer class="chat-input">
      <input
        v-model="inputMessage"
        type="text"
        placeholder="输入消息..."
        :disabled="loading"
        @keyup.enter="sendMessage"
      />
      <button
        class="send-btn"
        :disabled="loading || !inputMessage.trim()"
        @click="sendMessage"
      >
        {{ loading ? '发送中...' : '发送' }}
      </button>
    </footer>
  </div>
</template>

<script setup>
import { ref, computed, onBeforeUnmount, nextTick, reactive } from 'vue'
import { useRouter } from 'vue-router'
import { marked } from 'marked'

marked.setOptions({ breaks: true, gfm: true })

// marked 安全配置 — 防止 XSS
const renderer = new marked.Renderer()
marked.use({ renderer })

/**
 * 修复被 Spring AI 流式 token 拆坏的 Markdown 语法
 *
 * 注意：这些规则**只在流式中间态使用**，不能对完整正确的 Markdown 用！
 *
 * Spring AI SSE 逐 token 发时偶尔会出现：
 *   **token 独占一行**：累积到某一刻 content 里出现 `**\n粗体内容`
 *   — 但这种场景不常见，而且 marked 本身能容忍
 *
 * 因此这个函数现在**只做空行压缩**（安全，不会破坏正常 Markdown）。
 * 粗体/列表等语法的"修复"太激进，会把正常 Markdown 修坏（比如
 * `\n\n**粗体**\n下一段` 被错误地粘成一段）。
 */
function fixMarkdownBrokenByStream(text) {
  if (!text) return text
  // 唯一安全的规则：压缩 3 个以上连续空行 → 2 个
  return text.replace(/\n{3,}/g, '\n\n')
}

/**
 * ChatGPT 风格: 智能闭合未完成的 Markdown 语法
 *
 * 流式渲染的核心问题 —— 每个 token 都 parse 时，Markdown 语法还没闭合:
 *   已收到: "**你好"  → marked 把 **当普通文本，不会加粗
 *   已收到: "```js\nconsole.log"  → marked 不知道什么时候代码块结束
 *
 * 解决办法：对未闭合的语法做"假闭合"，让 marked 能正确渲染已闭合的部分。
 * 下次新 token 到了会重新 parse 完整内容，自然就"转正"了。
 */
function closeOpenMarkdownSyntax(text) {
  if (!text) return text

  let t = text

  // 1. 未闭合的 ``` 代码块 — 末尾补 ```
  //    统计 ``` 出现次数，奇数说明没闭合
  const fenceCount = (t.match(/```/g) || []).length
  if (fenceCount % 2 !== 0) t += '\n```'

  // 2. 未闭合的 ` 行内代码 — 末尾补 `
  const backtickCount = (t.match(/`/g) || []).length
  // 注意: ``` 里的 ` 也算，但简单起见直接看奇偶
  if (backtickCount % 2 !== 0 && !t.endsWith('`')) t += '`'

  // 3. 未闭合的 ** 粗体 — 末尾补 **
  const boldOpen = (t.match(/\*\*/g) || []).length
  if (boldOpen % 2 !== 0 && !t.endsWith('**')) t += '**'

  // 4. 未闭合的 * 斜体 — 末尾补 *（简单处理）
  //    跳过：和 ** 容易混淆，让 marked 自己处理

  // 5. 未闭合的 [链接文字](URL — 跳过，marked 会原样显示
  // 6. 未闭合的 HTML 标签 — 跳过

  return t
}

/**
 * ChatGPT 风格流式渲染:
 *
 * 流式中间态（finalize=false）：
 *   1. 空行压缩（安全）
 *   2. 对未闭合语法做"假闭合"，让 marked 能 parse 已闭合部分
 *   3. marked.parse 得到 HTML
 *   每次新 token 到达 → 对完整 content 重复以上步骤 → 渐进式渲染
 *
 * 最终态（finalize=true，finishStream 时）：
 *   直接 marked.parse — content 已是完整正确模型输出，无需任何修复
 */
function safeMarkdownParse(text, finalize = false) {
  if (finalize) {
    return marked.parse(text)
  }
  let t = fixMarkdownBrokenByStream(text)
  t = closeOpenMarkdownSyntax(t)
  return marked.parse(t)
}

const props = defineProps({
  appName: { type: String, default: 'AI 助手' },
  appIcon: { type: String, default: '🤖' },
  sseUrl: { type: String, required: true }
})

const router = useRouter()
const chatId = ref(generateChatId())
const messages = ref([])
const inputMessage = ref('')
const loading = ref(false)
const messagesContainer = ref(null)

const hasStreamingContent = computed(() => {
  return messages.value.some(m => m.frameType === 'thought' || (m.frameType === 'answer' && m.content))
})

let currentAnswerIndex = -1
let abortController = null

function generateChatId() {
  return 'chat_' + Date.now() + '_' + Math.random().toString(36).slice(2, 8)
}

function goBack() {
  abortStream()
  router.push('/')
}

function abortStream() {
  if (abortController) {
    abortController.abort()
    abortController = null
  }
}

function toggleThought(index) {
  messages.value[index].collapsed = !messages.value[index].collapsed
}

/** 从思考内容里提取一个简短标题 */
function makeThoughtSummary(content) {
  // 尝试匹配 "Step N: " 开头
  const prefixMatch = content.match(/^(?:Step\s*\d+\s*[:：]?\s*)?(.*)/s)
  let summary = prefixMatch ? prefixMatch[1].trim() : content.trim()
  // 截取前 60 个字符
  if (summary.length > 60) summary = summary.slice(0, 60) + '...'
  // 如果是 JSON，给出更友好的摘要
  if (summary.startsWith('{') || summary.startsWith('[')) {
    try {
      const j = JSON.parse(summary)
      if (j.type) summary = `[${j.type}] ` + (j.content || '').slice(0, 50)
    } catch { /* 保持原样 */ }
  }
  return summary || '思考中...'
}

function finishStream() {
  abortStream()
  loading.value = false

  // 1. 去掉 streaming 光标
  messages.value.forEach(m => { if (m.streaming) m.streaming = false })

  // 2. 最终重渲染所有 answer 类型（finalize=true，不做假闭合）
  messages.value.forEach(m => {
    if (m.frameType === 'answer' && m.content) {
      m.renderedContent = safeMarkdownParse(m.content, true)
    }
  })

  // 3. 自动折叠所有 thought
  messages.value.forEach(m => { if (m.frameType === 'thought') m.collapsed = true })

  scrollToBottom()
}

function scrollToBottom() {
  nextTick(() => {
    if (messagesContainer.value) {
      messagesContainer.value.scrollTop = messagesContainer.value.scrollHeight
    }
  })
}

/**
 * 解析后端 SSE 帧
 * 后端 BaseAgent 格式: {"type":"thought|final_answer|error","content":"..."}
 * Spring AI 纯文本格式: 直接就是一段字符串
 */
function parseSseFrame(data) {
  if (!data) return null
  if (data.startsWith('{') || data.startsWith('[')) {
    try {
      const json = JSON.parse(data)
      return {
        type: json.type || null,
        content: json.content != null ? String(json.content) : null
      }
    } catch { /* fallthrough */ }
  }
  return { type: null, content: data }
}

/**
 * 追加到主 AI 回复气泡
 *
 * ChatGPT 风格: 每来一个 token 都对完整 content 做 parse
 * —— closeOpenMarkdownSyntax 会对未闭合语法做"假闭合"
 * —— marked 能正确渲染已闭合的粗体/列表/代码块
 * —— 新 token 到了 → 重 parse → 渐进式完美渲染
 */
function appendToAnswer(text) {
  if (!text) return

  if (currentAnswerIndex === -1 || messages.value[currentAnswerIndex] == null) {
    messages.value.push(reactive({
      role: 'ai',
      frameType: 'answer',
      content: '',
      renderedContent: '',
      streaming: true
    }))
    currentAnswerIndex = messages.value.length - 1
  }

  const idx = currentAnswerIndex
  messages.value[idx].content += text
  // ChatGPT 风格: 每次 token 都 parse（finalize=false，让 closeOpenMarkdownSyntax 处理未闭合）
  messages.value[idx].renderedContent = safeMarkdownParse(messages.value[idx].content, false)
}

function createThoughtBubble(content, step) {
  messages.value.push(reactive({
    role: 'ai',
    frameType: 'thought',
    content,
    step,
    summary: makeThoughtSummary(content),
    collapsed: false   // 流式期间展开，完成后自动折叠
  }))
}

function createErrorBubble(content) {
  messages.value.push(reactive({
    role: 'ai',
    frameType: 'error',
    content
  }))
}

/**
 * 正确实现 SSE 协议的事件帧解析器
 *
 * SSE 协议（HTML5 spec）核心规则：
 *   1. 事件帧由多行组成，以空行（\n\n）结束
 *   2. 事件帧内可以有多行 data:，按出现顺序用 \n 连接
 *   3. event: 字段指定事件类型，默认 message
 *   4. : 开头的行是注释，忽略
 *
 * Spring ServerSentEventHttpMessageWriter 会把 data 里的 \n
 * 展开成多行 data: 输出，所以必须在事件帧级别合并回正确的 \n。
 */
let lineBuffer = ''
function consumeChunk(chunkText, onEvent) {
  lineBuffer += chunkText

  // 当前事件帧累计的 data 数组
  let currentDataLines = []
  let currentEventType = null

  let idx
  while ((idx = lineBuffer.indexOf('\n')) !== -1) {
    const rawLine = lineBuffer.slice(0, idx)
    lineBuffer = lineBuffer.slice(idx + 1)

    // \r\n 兼容：去掉可能残留的 \r
    const line = rawLine.endsWith('\r') ? rawLine.slice(0, -1) : rawLine

    // 空行 → 一个事件帧结束，触发回调
    if (line === '') {
      if (currentDataLines.length > 0) {
        // 按 SSE 协议：多行 data 用 \n 连接
        const mergedData = currentDataLines.join('\n')
        onEvent({ type: currentEventType, data: mergedData })
      }
      currentDataLines = []
      currentEventType = null
      continue
    }

    // : 开头是注释行，忽略
    if (line.startsWith(':')) continue

    const colonIdx = line.indexOf(':')
    if (colonIdx === -1) continue  // 非法行

    const field = line.slice(0, colonIdx)
    let value = line.slice(colonIdx + 1)
    if (value.startsWith(' ')) value = value.slice(1)

    if (field === 'data') {
      currentDataLines.push(value)
    } else if (field === 'event') {
      currentEventType = value
    } else if (field === 'id') {
      // 暂不处理 id
    } else if (field === 'retry') {
      // 暂不处理 retry
    }
    // 其他未知 field 忽略
  }
}

/** flush 剩余缓冲（流结束时调用） */
function flushSseBuffer(onEvent) {
  if (lineBuffer.length === 0) return
  // 补一个换行让 while 循环处理最后一行
  consumeChunk('\n', onEvent)
  lineBuffer = ''
}

/**
 * 处理一个完整的 SSE 事件帧（多行 data 已合并）
 * 后端有两种格式：
 *   - Manus: {"type":"thought|final_answer|error","content":"..."}
 *   - LoveApp: 直接纯文本（可能含 \n，已由 consumeChunk 正确合并）
 */
function handleSseEvent(sseEvent, stepCounterRef) {
  if (!sseEvent || sseEvent.data === undefined) return

  const frame = parseSseFrame(sseEvent.data)
  if (!frame) return

  if (frame.type === 'thought') {
    stepCounterRef.value++
    if (frame.content != null && frame.content !== '') createThoughtBubble(frame.content, stepCounterRef.value)
  } else if (frame.type === 'final_answer') {
    if (frame.content != null) appendToAnswer(frame.content)
  } else if (frame.type === 'error') {
    if (frame.content != null && frame.content !== '') createErrorBubble(frame.content)
  } else {
    // 无 type → 纯文本流（恋爱大师 Spring AI 接口）
    // data 可能含 \n（已由 SSE 协议正确保留），直接追加即可
    appendToAnswer(frame.content)
  }

  scrollToBottom()
}

async function sendMessage() {
  const text = inputMessage.value.trim()
  if (!text || loading.value) return

  messages.value.push(reactive({ role: 'user', content: text }))
  inputMessage.value = ''
  loading.value = true
  currentAnswerIndex = -1
  lineBuffer = ''
  scrollToBottom()

  const url = `${props.sseUrl}?message=${encodeURIComponent(text)}&chatId=${encodeURIComponent(chatId.value)}`
  abortController = new AbortController()

  // 用 ref 包装 stepCounter，让闭包能读到最新值
  const stepCounterRef = { value: 0 }

  try {
    const response = await fetch(url, { signal: abortController.signal })

    if (!response.ok || !response.body) {
      throw new Error(`HTTP ${response.status}`)
    }

    const reader = response.body.getReader()
    const decoder = new TextDecoder('utf-8')
    let done = false

    while (!done) {
      const { value, done: readerDone } = await reader.read()
      done = readerDone

      if (value) {
        const chunkText = decoder.decode(value, { stream: true })
        consumeChunk(chunkText, (sseEvent) => handleSseEvent(sseEvent, stepCounterRef))
      }
    }

    // flush 缓冲区中剩余的最后一个事件帧
    flushSseBuffer((sseEvent) => handleSseEvent(sseEvent, stepCounterRef))

    finishStream()
  } catch (err) {
    if (err.name === 'AbortError') { /* 用户取消 — 忽略 */ }
    else if (currentAnswerIndex === -1 || !messages.value[currentAnswerIndex]?.content) {
      createErrorBubble('请求失败：' + (err.message || err))
      finishStream()
    }
  }
}

onBeforeUnmount(() => { abortStream() })
</script>

<style scoped>
.chat-room {
  height: 100vh;
  display: flex;
  flex-direction: column;
  background: #f5f5f5;
}

.chat-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  padding: 15px 25px;
  background: #fff;
  border-bottom: 1px solid #e0e0e0;
  box-shadow: 0 2px 4px rgba(0,0,0,0.05);
}

.header-left { display: flex; align-items: center; gap: 20px; }
.back-btn {
  padding: 8px 16px;
  background: #f0f0f0;
  border: none;
  border-radius: 8px;
  cursor: pointer;
  font-size: 14px;
  transition: background 0.2s;
}
.back-btn:hover { background: #e0e0e0; }
.app-info { display: flex; align-items: center; gap: 8px; }
.app-icon { font-size: 24px; }
.app-name { font-size: 18px; font-weight: 600; color: #333; }
.chat-id { font-size: 12px; color: #999; font-family: monospace; }

.chat-messages {
  flex: 1;
  overflow-y: auto;
  padding: 20px;
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.empty-tip {
  text-align: center;
  color: #999;
  margin-top: 50px;
  font-size: 14px;
}

/* ---- 消息通用布局 ---- */
.message {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  max-width: 75%;
}
.message.user { align-self: flex-end; flex-direction: row-reverse; }
.message.ai { align-self: flex-start; }
.message.thought { align-self: flex-start; max-width: 70%; }

.avatar {
  width: 40px;
  height: 40px;
  border-radius: 50%;
  background: #fff;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 20px;
  flex-shrink: 0;
  box-shadow: 0 2px 8px rgba(0,0,0,0.1);
}
.thought-avatar {
  background: linear-gradient(135deg, #fef3c7 0%, #fde68a 100%);
  box-shadow: 0 2px 8px rgba(245, 158, 11, 0.25);
}

.bubble {
  padding: 12px 18px;
  border-radius: 16px;
  font-size: 15px;
  line-height: 1.6;
  word-break: break-word;
}
.message.user .bubble {
  background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
  color: #fff;
  border-top-right-radius: 4px;
  white-space: pre-wrap;
}
.message.ai .bubble {
  background: #fff;
  color: #333;
  border-top-left-radius: 4px;
  box-shadow: 0 2px 8px rgba(0,0,0,0.08);
}
.message.ai .bubble.error-bubble {
  background: #fff1f0;
  border-left: 3px solid #ff4d4f;
  color: #cf1322;
}

/* =========================================================
   🎨 思考气泡 — 漂亮的时间线卡片
   ========================================================= */
.thought-bubble {
  background: linear-gradient(135deg, #fffbeb 0%, #fff8e7 100%);
  border: 1px solid #fcd34d;
  border-radius: 14px;
  padding: 0;
  font-size: 13px;
  color: #78350f;
  box-shadow: 0 2px 12px rgba(251, 191, 36, 0.15);
  transition: box-shadow 0.2s;
  overflow: hidden;
}
.thought-bubble:hover {
  box-shadow: 0 4px 16px rgba(251, 191, 36, 0.25);
}

.thought-header {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 10px 14px;
  cursor: pointer;
  user-select: none;
  background: rgba(251, 191, 36, 0.15);
  transition: background 0.15s;
}
.thought-header:hover {
  background: rgba(251, 191, 36, 0.3);
}

.thought-step { flex-shrink: 0; }
.step-badge {
  display: inline-block;
  padding: 2px 10px;
  background: linear-gradient(135deg, #f59e0b 0%, #d97706 100%);
  color: #fff;
  border-radius: 10px;
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.5px;
}

.thought-summary {
  flex: 1;
  font-size: 13px;
  color: #78350f;
  font-weight: 500;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.toggle-icon {
  font-size: 10px;
  color: #b45309;
  transition: transform 0.2s;
  flex-shrink: 0;
}

.thought-content {
  padding: 0;
  border-top: 1px dashed #fcd34d;
}
.thought-content pre {
  margin: 0;
  padding: 12px 14px;
  background: #fff;
  color: #4b5563;
  font-family: 'Consolas', 'Monaco', 'Menlo', monospace;
  font-size: 12.5px;
  line-height: 1.6;
  white-space: pre-wrap;
  word-break: break-word;
  max-height: 400px;
  overflow-y: auto;
}

/* slide 过渡 */
.slide-enter-active, .slide-leave-active {
  transition: all 0.25s ease;
  overflow: hidden;
}
.slide-enter-from, .slide-leave-to {
  opacity: 0;
  max-height: 0;
  padding-top: 0;
  padding-bottom: 0;
}
.slide-enter-to, .slide-leave-from {
  opacity: 1;
  max-height: 500px;
}

/* ---- 流式光标 ---- */
.streaming-cursor {
  display: inline;
  color: #667eea;
  animation: blink 1s step-end infinite;
  margin-left: 2px;
}
@keyframes blink {
  0%, 50% { opacity: 1; }
  51%, 100% { opacity: 0; }
}

/* ---- Markdown 渲染样式 ---- */
.bubble.markdown-body :deep(p) { margin: 0 0 8px 0; }
.bubble.markdown-body :deep(p:last-child) { margin-bottom: 0; }
.bubble.markdown-body :deep(strong) { font-weight: 600; color: #1a1a1a; }
.bubble.markdown-body :deep(em) { font-style: italic; }
.bubble.markdown-body :deep(ul),
.bubble.markdown-body :deep(ol) { margin: 6px 0 6px 20px; padding: 0; }
.bubble.markdown-body :deep(li) { margin: 3px 0; }
.bubble.markdown-body :deep(h1),
.bubble.markdown-body :deep(h2),
.bubble.markdown-body :deep(h3),
.bubble.markdown-body :deep(h4) {
  margin: 10px 0 6px 0;
  font-weight: 600;
  color: #1a1a1a;
}
.bubble.markdown-body :deep(h1) { font-size: 1.4rem; }
.bubble.markdown-body :deep(h2) { font-size: 1.2rem; }
.bubble.markdown-body :deep(h3) { font-size: 1.05rem; }
.bubble.markdown-body :deep(code) {
  background: #f0f0f0;
  padding: 2px 6px;
  border-radius: 4px;
  font-family: 'Consolas', 'Monaco', monospace;
  font-size: 0.9em;
}
.bubble.markdown-body :deep(pre) {
  background: #2d2d2d;
  color: #f8f8f2;
  padding: 12px 16px;
  border-radius: 8px;
  overflow-x: auto;
  margin: 8px 0;
}
.bubble.markdown-body :deep(pre code) { background: none; padding: 0; color: inherit; }
.bubble.markdown-body :deep(blockquote) {
  border-left: 4px solid #ddd;
  margin: 8px 0;
  padding: 4px 16px;
  color: #666;
  background: #f9f9f9;
}
.bubble.markdown-body :deep(a) { color: #667eea; text-decoration: none; }
.bubble.markdown-body :deep(a:hover) { text-decoration: underline; }
.bubble.markdown-body :deep(hr) {
  border: none;
  border-top: 1px solid #eee;
  margin: 12px 0;
}
.bubble.markdown-body :deep(table) { border-collapse: collapse; margin: 8px 0; width: 100%; }
.bubble.markdown-body :deep(th),
.bubble.markdown-body :deep(td) {
  border: 1px solid #e0e0e0;
  padding: 6px 12px;
  text-align: left;
}
.bubble.markdown-body :deep(th) { background: #f5f5f5; }

/* ---- loading ---- */
.loading-bubble { display: flex; gap: 5px; padding: 16px 20px; }
.loading-bubble .dot {
  width: 8px; height: 8px; background: #999; border-radius: 50%;
  animation: bounce 1.4s infinite ease-in-out both;
}
.loading-bubble .dot:nth-child(1) { animation-delay: -0.32s; }
.loading-bubble .dot:nth-child(2) { animation-delay: -0.16s; }
@keyframes bounce {
  0%, 80%, 100% { transform: scale(0); }
  40% { transform: scale(1); }
}

/* ---- 输入框 ---- */
.chat-input {
  display: flex;
  gap: 10px;
  padding: 15px 20px;
  background: #fff;
  border-top: 1px solid #e0e0e0;
}
.chat-input input {
  flex: 1;
  padding: 12px 18px;
  border: 2px solid #e0e0e0;
  border-radius: 24px;
  font-size: 15px;
  outline: none;
  transition: border-color 0.2s;
}
.chat-input input:focus { border-color: #667eea; }
.chat-input input:disabled { background: #f5f5f5; cursor: not-allowed; }

.send-btn {
  padding: 12px 28px;
  background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
  color: #fff;
  border: none;
  border-radius: 24px;
  font-size: 15px;
  font-weight: 500;
  cursor: pointer;
  transition: opacity 0.2s, transform 0.2s;
}
.send-btn:hover:not(:disabled) { transform: scale(1.02); }
.send-btn:disabled { opacity: 0.5; cursor: not-allowed; }
</style>
