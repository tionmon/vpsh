#!/bin/bash

# ============================================
# WUD (What's Up Docker) 一键安装脚本
# ============================================

set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 打印信息函数
print_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# 读取交互输入 (同时兼容 bash <(curl ...) 与 curl | bash)
prompt_read() {
    local prompt_text="$1"
    local var_name="$2"
    if [ -r /dev/tty ]; then
        read -r -p "$prompt_text" "$var_name" < /dev/tty
    else
        read -r -p "$prompt_text" "$var_name"
    fi
}

# 检测提权前缀
if [ "${EUID:-$(id -u)}" -eq 0 ]; then
    SUDO=""
elif command -v sudo &> /dev/null; then
    SUDO="sudo"
else
    print_error "当前不是 root 用户且未安装 sudo，请使用 root 运行或先安装 sudo"
    exit 1
fi

# ============================================
# 0. 预输入 - 安装目录
# ============================================
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  WUD (What's Up Docker) 一键安装${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""

prompt_read "请输入安装目录 [默认: /home/docker/wud]: " INSTALL_DIR
INSTALL_DIR=${INSTALL_DIR:-/home/docker/wud}

prompt_read "请输入 WUD 管理员用户名 [默认: admin]: " ADMIN_USER
ADMIN_USER=${ADMIN_USER:-admin}

prompt_read "请输入 WUD 管理员密码 [留空自动生成]: " ADMIN_PASS
if [ -z "$ADMIN_PASS" ]; then
    ADMIN_PASS=$(tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 20 || true)
    if [ ${#ADMIN_PASS} -lt 12 ]; then
        ADMIN_PASS=$(openssl rand -hex 12 2>/dev/null || date +%s%N | sha256sum | head -c 20)
    fi
fi

# 转义 compose 双引号字符串中的特殊字符 (\, ", $)
escape_compose_val() {
    local val="$1"
    val=${val//\\/\\\\}
    val=${val//\"/\\\"}
    val=${val//\$/\$\$}
    printf '%s' "$val"
}

ADMIN_USER_ESCAPED=$(escape_compose_val "$ADMIN_USER")
ADMIN_PASS_ESCAPED=$(escape_compose_val "$ADMIN_PASS")

# 检测目录是否存在且不为空
if [ -d "$INSTALL_DIR" ] && [ -n "$(ls -A "$INSTALL_DIR" 2>/dev/null)" ]; then
    print_warn "目录 $INSTALL_DIR 已存在且不为空!"
    ls -lh "$INSTALL_DIR"
    echo ""
    prompt_read "是否继续安装? (y/N): " CONTINUE
    if [[ ! "$CONTINUE" =~ ^[Yy]$ ]]; then
        print_info "安装已取消"
        exit 0
    fi
fi

print_info "安装目录: $INSTALL_DIR"
echo ""

# ============================================
# 1. 检查必要工具 (不再执行全系统 full-upgrade)
# ============================================
if ! command -v curl &> /dev/null; then
    print_info "未检测到 curl，正在安装..."
    if command -v apt-get &> /dev/null; then
        $SUDO apt-get update -y && $SUDO apt-get install -y curl
    elif command -v dnf &> /dev/null; then
        $SUDO dnf install -y curl
    elif command -v yum &> /dev/null; then
        $SUDO yum install -y curl
    elif command -v apk &> /dev/null; then
        $SUDO apk add --no-cache curl
    else
        print_error "未找到受支持的包管理器，请手动安装 curl 后重试"
        exit 1
    fi
    print_info "curl 安装完成"
else
    print_info "检测到 curl 已安装"
fi
echo ""

# ============================================
# 2. 检测并安装 Docker
# ============================================
if command -v docker &> /dev/null; then
    print_info "检测到 Docker 已安装"
    docker --version
else
    print_warn "未检测到 Docker，开始安装..."

    # 检测是否为中国大陆
    print_info "正在检测网络位置..."
    if curl -s --connect-timeout 3 https://www.google.com > /dev/null 2>&1; then
        print_info "检测到非中国大陆网络，使用官方源安装 Docker..."
        curl -fsSL https://get.docker.com | $SUDO bash -s docker
    else
        print_info "检测到中国大陆网络，使用阿里云镜像安装 Docker..."
        curl -fsSL https://get.docker.com | $SUDO bash -s docker --mirror Aliyun
    fi

    # 启用 Docker 服务
    if command -v systemctl &> /dev/null; then
        $SUDO systemctl enable docker
        $SUDO systemctl start docker
    fi

    print_info "Docker 安装完成"
    docker --version
fi

# 确定调用 Docker 的命令前缀 (当前用户无权访问 docker.sock 时自动提权)
if docker info &> /dev/null; then
    DOCKER_CMD="docker"
else
    DOCKER_CMD="${SUDO:+$SUDO }docker"
fi

# 检测 Docker Compose
if $DOCKER_CMD compose version &> /dev/null; then
    COMPOSE_CMD="$DOCKER_CMD compose"
elif command -v docker-compose &> /dev/null; then
    if [ "$DOCKER_CMD" = "docker" ]; then
        COMPOSE_CMD="docker-compose"
    else
        COMPOSE_CMD="$SUDO docker-compose"
    fi
else
    print_error "未检测到 docker compose 或 docker-compose，请先安装 Docker Compose 插件"
    exit 1
fi

echo ""

# ============================================
# 3. 创建安装目录和 compose 文件
# ============================================
print_info "创建安装目录: $INSTALL_DIR"
$SUDO mkdir -p "$INSTALL_DIR"
if [ -n "$SUDO" ] && [ ! -w "$INSTALL_DIR" ]; then
    $SUDO chown "$(id -u):$(id -g)" "$INSTALL_DIR"
fi
cd "$INSTALL_DIR"

print_info "创建 docker-compose.yaml 文件..."
cat > docker-compose.yaml <<EOF
# version: "3.8"

services:
  wud:
    image: getwud/wud:latest
    container_name: wud
    restart: unless-stopped
    # 如需开启 Web UI，可取消下方注释 (建议仅监听本地后通过反代访问)
    # ports:
    #   - "127.0.0.1:3000:3000"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - ./store:/store
    environment:
      - TZ=Asia/Shanghai

      # 管理员认证 (WUD 9.x 强制要求)
      - "WUD_AUTH_ADMIN_USER=${ADMIN_USER_ESCAPED}"
      - "WUD_AUTH_ADMIN_PASSWORD=${ADMIN_PASS_ESCAPED}"

      # 本机 Docker watcher
      - WUD_WATCHER_LOCAL_SOCKET=/var/run/docker.sock

      # 关键: 默认不监控任何容器 (需在容器上添加 wud.watch=true)
      - WUD_WATCHER_LOCAL_WATCHBYDEFAULT=false

      # 每 12 小时扫描一次
      - WUD_WATCHER_LOCAL_CRON=0 */12 * * *

      # 自动更新 + 更新后清理旧镜像
      - WUD_TRIGGER_DOCKER_AUTO_PRUNE=true

      # 关键: 默认不自动关联所有已监控容器
      # 仅对显式添加了 wud.trigger.include=docker.auto 的容器执行自动更新
      - WUD_TRIGGER_DOCKER_AUTO_INCLUDEBYDEFAULT=false
EOF
chmod 600 docker-compose.yaml

print_info "docker-compose.yaml 文件创建成功"
echo ""

# ============================================
# 4. 启动 WUD
# ============================================
print_info "正在启动 WUD 容器..."
$COMPOSE_CMD up -d

echo ""
print_info "WUD 容器启动成功!"

# 检查容器状态
sleep 2
$DOCKER_CMD ps -a --filter "name=^/wud$"

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  WUD 安装完成!${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo -e "安装目录: ${YELLOW}$INSTALL_DIR${NC}"
echo -e "配置文件: ${YELLOW}$INSTALL_DIR/docker-compose.yaml${NC}"
echo -e "管理员账号: ${YELLOW}$ADMIN_USER${NC}"
echo -e "管理员密码: ${YELLOW}$ADMIN_PASS${NC}"
echo ""
echo -e "${YELLOW}使用说明:${NC}"
echo ""
echo -e "1️⃣  ${GREEN}只监控 (不自动更新)${NC}"
echo -e "   在容器的 docker-compose.yaml 中添加:"
echo -e "   ${YELLOW}labels:${NC}"
echo -e "   ${YELLOW}  - \"wud.watch=true\"${NC}"
echo ""
echo -e "2️⃣  ${GREEN}监控 + 自动更新${NC}"
echo -e "   在容器的 docker-compose.yaml 中添加:"
echo -e "   ${YELLOW}labels:${NC}"
echo -e "   ${YELLOW}  - \"wud.watch=true\"${NC}"
echo -e "   ${YELLOW}  - \"wud.trigger.include=docker.auto\"${NC}"
echo ""
echo -e "💡 ${YELLOW}提示:${NC} 若监控 Docker Hub 的 ${YELLOW}:latest${NC} 等浮动标签镜像，请同时添加:"
echo -e "   ${YELLOW}  - \"wud.watch.digest=true\"${NC}"
echo ""
echo -e "${YELLOW}常用命令:${NC}"
echo -e "  查看日志: ${GREEN}docker logs -f wud${NC}"
echo -e "  重启容器: ${GREEN}docker restart wud${NC}"
echo -e "  停止容器: ${GREEN}docker stop wud${NC}"
echo -e "  启动容器: ${GREEN}docker start wud${NC}"
echo ""
echo -e "${GREEN}========================================${NC}"
