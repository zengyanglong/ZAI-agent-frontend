# ============================================================================
#  ZAI Agent Frontend — 微信云托管版
#
#  多阶段构建：node:20-alpine 编译 → nginx:alpine 托管
#  运行时通过环境变量 BACKEND_URL 指定后端服务地址
#  微信云托管部署时在控制台配置 BACKEND_URL=https://你的后端服务域名
# ============================================================================

# ---------- 阶段 1: 构建 ----------
FROM node:20-alpine AS builder

WORKDIR /app

# 先拷贝依赖清单，利用 Docker 缓存层
COPY package.json package-lock.json* ./
RUN npm ci --registry https://registry.npmmirror.com

# 拷贝源码并构建
COPY . .
RUN npm run build

# ---------- 阶段 2: 运行 ----------
FROM nginx:alpine AS runtime

# 接受运行时注入的后端地址（微信云托管在控制台配置）
ENV BACKEND_URL=http://localhost:8123

# 拷贝 nginx 模板（占位符会在容器启动时由 envsubst 替换）
COPY docker/nginx.conf /etc/nginx/templates/default.conf.template

# 把 vite build 产出的 dist 丢给 nginx
COPY --from=builder /app/dist /usr/share/nginx/html

EXPOSE 80

# 微信云托管健康检查
HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -qO- http://localhost/healthz || exit 1

CMD ["nginx", "-g", "daemon off;"]
