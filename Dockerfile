# Node dependencies stage
# 国内网络：基础镜像改走 Docker Hub 官方源，配合 daemon 加速器或直连均可
FROM docker.io/library/node:22-alpine AS frontend-dependencies
WORKDIR /app

# Install pnpm 10 (latest stable, works reliably in Alpine)
# 国内网络：pnpm 本体走 npmmirror
RUN npm install -g pnpm@10 --registry=https://registry.npmmirror.com

# Copy package.json and lockfile to leverage caching
COPY frontend/package.json frontend/pnpm-lock.yaml ./
# 国内网络：依赖下载走 npmmirror
ENV npm_config_registry=https://registry.npmmirror.com
RUN pnpm install --frozen-lockfile

# Build Nuxt (frontend) stage
FROM docker.io/library/node:22-alpine AS frontend-builder
WORKDIR /app

# Install pnpm 10 (latest stable)
RUN npm install -g pnpm@10 --registry=https://registry.npmmirror.com

# Copy over source files and node_modules from dependencies stage
COPY frontend . 
COPY --from=frontend-dependencies /app/node_modules ./node_modules
RUN pnpm build

# Go dependencies stage
FROM docker.io/library/golang:alpine AS builder-dependencies
WORKDIR /go/src/app

# 国内网络：Go 模块走 goproxy.cn
ENV GOPROXY=https://goproxy.cn,direct
# Copy go.mod and go.sum for better caching
COPY ./backend/go.mod ./backend/go.sum ./
RUN go mod download

# Build API stage
FROM docker.io/library/golang:alpine AS builder
ARG TARGETOS
ARG TARGETARCH
ARG BUILD_TIME
ARG COMMIT
ARG VERSION

# Install necessary build tools
# 国内网络：apk 仓库换清华镜像（仅替换域名，版本路径不变）
RUN sed -i 's|https://dl-cdn.alpinelinux.org|https://mirrors.tuna.tsinghua.edu.cn|g' /etc/apk/repositories && \
    apk update && \
    apk upgrade && \
    apk add --no-cache git build-base gcc g++ && \
    if [ "$TARGETARCH" != "arm" ] || [ "$TARGETARCH" != "riscv64" ]; then apk --no-cache add libwebp libavif libheif libjxl; fi

WORKDIR /go/src/app

# 国内网络：兜底 GOPROXY，正常时命中缓存不触发下载
ENV GOPROXY=https://goproxy.cn,direct
# Copy Go modules (from dependencies stage) and source code
COPY --from=builder-dependencies /go/pkg/mod /go/pkg/mod
COPY ./backend .

# Clear old public files and copy new ones from frontend build
RUN rm -rf ./app/api/public
COPY --from=frontend-builder /app/.output/public ./app/api/static/public

# Use cache for Go build artifacts
RUN --mount=type=cache,target=/root/.cache/go-build \
    if [ "$TARGETARCH" = "arm" ] || [ "$TARGETARCH" = "riscv64" ];  \
    then echo "nodynamic" $TARGETOS $TARGETARCH; CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build \
        -ldflags "-s -w -X main.commit=$COMMIT -X main.buildTime=$BUILD_TIME -X main.version=$VERSION" \
        -tags nodynamic -o /go/bin/api -v ./app/api/*.go; \
    else \
         echo $TARGETOS $TARGETARCH; CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build \
        -ldflags "-s -w -X main.commit=$COMMIT -X main.buildTime=$BUILD_TIME -X main.version=$VERSION" \
        -o /go/bin/api -v ./app/api/*.go; \
    fi

# Production stage
FROM docker.io/library/alpine:latest
ENV HBOX_MODE=production
ENV HBOX_STORAGE_CONN_STRING=file:///?no_tmp_dir=true
ENV HBOX_STORAGE_PREFIX_PATH=data
ENV HBOX_DATABASE_SQLITE_PATH=/data/homebox.db?_pragma=busy_timeout=2000&_pragma=journal_mode=WAL&_fk=1&_time_format=sqlite
# 服务端标签渲染使用中文字体（内置 Go 字体无中文字形），Noto Sans SC 为可变字体，默认 Regular 字重
ENV HBOX_LABEL_MAKER_REGULAR_FONT_PATH=/app/fonts/NotoSansSC-Regular.ttf
ENV HBOX_LABEL_MAKER_BOLD_FONT_PATH=/app/fonts/NotoSansSC-Regular.ttf

# Install necessary runtime dependencies
# 国内网络：apk 换清华镜像
# 中文字体不在容器内下载（jsdelivr 在构建容器内不稳定，2026-12-21 笔记本实施两次 wget 中断），
# 改为构建前在宿主机预下载到构建上下文 fonts/ 目录，由下方 COPY 注入
RUN sed -i 's|https://dl-cdn.alpinelinux.org|https://mirrors.tuna.tsinghua.edu.cn|g' /etc/apk/repositories && \
    apk --no-cache add ca-certificates wget mosquitto-clients && \
    if [ "$TARGETARCH" != "arm" ] || [ "$TARGETARCH" != "riscv64" ]; then apk --no-cache add libwebp libavif libheif libjxl; fi

# Create application directory and copy over built Go binary
RUN mkdir -p /app
# 中文字体由构建上下文注入；构建上下文缺失该文件时 docker build 直接报错，不会静默缺字
COPY fonts/NotoSansSC-Regular.ttf /app/fonts/NotoSansSC-Regular.ttf
COPY --from=builder /go/bin/api /app
RUN chmod +x /app/api

# Labels and configuration for the final image
LABEL Name=homebox Version=0.0.1
LABEL org.opencontainers.image.source="https://github.com/sysadminsmedia/homebox"

# Expose necessary ports for Homebox
EXPOSE 7745
WORKDIR /app

# Healthcheck configuration
# Shell logic normalizes HBOX_WEB_APP_BASE to always have leading+trailing
# slash (e.g. "homebox" -> "/homebox/") to match Go's normalizePath().
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD sh -c 'B="${HBOX_WEB_APP_BASE:-/}"; B="/${B#/}"; B="${B%/}/"; wget --no-verbose --tries=1 -O - "http://localhost:7745${B}api/v1/status"'

# Persist volume
VOLUME [ "/data" ]

# Entrypoint and CMD
ENTRYPOINT [ "/app/api" ]
CMD [ "/data/config.yml" ]
