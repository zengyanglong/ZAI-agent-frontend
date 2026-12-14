<template>
  <ChatRoom
    app-name="AI 恋爱大师"
    app-icon="💕"
    sse-url="/api/ai/love_app/chat/sse"
  />
</template>

<script setup>
import ChatRoom from '@/components/ChatRoom.vue'
</script>
