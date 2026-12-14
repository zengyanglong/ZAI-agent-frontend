<template>
  <div class="home">
    <h1 class="title">🤖 ZAI Agent 应用中心</h1>
    <p class="subtitle">选择一个应用开始体验智能对话</p>
    <div class="cards">
      <div class="card love-card" @click="goTo('/love-chat')">
        <div class="icon">💕</div>
        <h2>AI 恋爱大师</h2>
        <p>智能情感顾问，帮你解决恋爱中的困惑</p>
      </div>
      <div class="card manus-card" @click="goTo('/manus-chat')">
        <div class="icon">🧠</div>
        <h2>AI 超级智能体</h2>
        <p>全能智能助手，回答问题、分析任务、帮你搞定一切</p>
      </div>
    </div>
  </div>
</template>

<script setup>
import { useRouter } from 'vue-router'

const router = useRouter()
const goTo = (path) => router.push(path)
</script>

<style scoped>
.home {
  min-height: 100vh;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
  padding: 20px;
}

.title {
  color: #fff;
  font-size: 2.5rem;
  margin-bottom: 10px;
  text-shadow: 2px 2px 4px rgba(0,0,0,0.2);
}

.subtitle {
  color: rgba(255,255,255,0.85);
  font-size: 1.1rem;
  margin-bottom: 50px;
}

.cards {
  display: flex;
  gap: 30px;
  flex-wrap: wrap;
  justify-content: center;
}

.card {
  width: 300px;
  padding: 40px 30px;
  background: rgba(255,255,255,0.95);
  border-radius: 20px;
  box-shadow: 0 10px 40px rgba(0,0,0,0.2);
  cursor: pointer;
  transition: transform 0.3s ease, box-shadow 0.3s ease;
  text-align: center;
}

.card:hover {
  transform: translateY(-10px);
  box-shadow: 0 20px 50px rgba(0,0,0,0.3);
}

.icon {
  font-size: 60px;
  margin-bottom: 20px;
}

.card h2 {
  color: #333;
  font-size: 1.5rem;
  margin-bottom: 10px;
}

.card p {
  color: #666;
  font-size: 0.95rem;
  line-height: 1.6;
}

.love-card {
  border-top: 4px solid #ff6b9d;
}

.manus-card {
  border-top: 4px solid #4facfe;
}
</style>
