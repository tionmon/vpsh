#!/usr/bin/env bash

set -Eeuo pipefail

export DEBIAN_FRONTEND=noninteractive

OFFICIAL_MIRROR="https://download.docker.com"
ALIYUN_MIRROR="https://mirrors.aliyun.com/docker-ce"
INSTALL_MODE="interactive"

log() {
    echo
    echo ">>> $*"
}

error_exit() {
    echo
    echo "错误：$*" >&2
    exit 1
}

usage() {
    echo "用法："
    echo "  sudo bash install-docker.sh              交互式选择安装源"
    echo "  sudo bash install-docker.sh --auto       自动选择安装源"
    echo "  sudo bash install-docker.sh --official   使用 Docker 官方源"
    echo "  sudo bash install-docker.sh --aliyun     使用阿里云镜像源"
    exit 0
}

for arg in "$@"; do
    case "$arg" in
        --auto) INSTALL_MODE="auto" ;;
        --official) INSTALL_MODE="official" ;;
        --aliyun) INSTALL_MODE="aliyun" ;;
        -h|--help) usage ;;
        *) error_exit "未知参数：${arg}" ;;
    esac
done

if [[ "${EUID}" -ne 0 ]]; then
    error_exit "请使用 root 用户或 sudo 执行此脚本"
fi

if [[ ! -f /etc/os-release ]]; then
    error_exit "无法识别当前操作系统"
fi

source /etc/os-release

if [[ "${ID}" != "debian" ]]; then
    error_exit "此脚本仅支持 Debian，当前系统：${ID:-unknown}"
fi

ARCH="$(dpkg --print-architecture)"
CODENAME="${VERSION_CODENAME:-}"

case "${CODENAME}" in
    bookworm) DEBIAN_VERSION="Debian 12" ;;
    trixie) DEBIAN_VERSION="Debian 13" ;;
    *) error_exit "当前 Debian 版本暂不支持，检测到代号：${CODENAME:-unknown}" ;;
esac

case "${ARCH}" in
    amd64|arm64|armhf|ppc64el|s390x) ;;
    *) error_exit "当前 CPU 架构暂不支持：${ARCH}" ;;
esac

log "检测到系统：${DEBIAN_VERSION}"
log "系统代号：${CODENAME}"
log "CPU 架构：${ARCH}"

if [[ "${INSTALL_MODE}" == "interactive" ]]; then
    echo
    echo "请选择 Docker 软件源："
    echo "  1) Docker 官方源"
    echo "  2) 阿里云镜像源"
    echo "  3) 自动选择：优先官方源，失败后使用阿里云源"
    echo
    read -r -p "请输入选项 [1-3，默认 3]： " choice
    choice="${choice:-3}"
    case "${choice}" in
        1) INSTALL_MODE="official" ;;
        2) INSTALL_MODE="aliyun" ;;
        3) INSTALL_MODE="auto" ;;
        *) error_exit "无效选项：${choice}" ;;
    esac
fi

if [[ "${INSTALL_MODE}" == "auto" ]]; then
    log "检测 Docker 官方源网络连接"
    if curl -fsSL --connect-timeout 8 --max-time 15 \
        "${OFFICIAL_MIRROR}/linux/debian/gpg" -o /dev/null; then
        INSTALL_MODE="official"
        log "Docker 官方源可以访问，将使用官方源"
    else
        INSTALL_MODE="aliyun"
        log "Docker 官方源无法访问，将切换到阿里云镜像源"
    fi
fi

case "${INSTALL_MODE}" in
    official)
        DOCKER_MIRROR="${OFFICIAL_MIRROR}"
        SOURCE_NAME="Docker 官方源"
        ;;
    aliyun)
        DOCKER_MIRROR="${ALIYUN_MIRROR}"
        SOURCE_NAME="阿里云镜像源"
        ;;
    *) error_exit "无法确定 Docker 软件源" ;;
esac

log "当前使用：${SOURCE_NAME}"
log "安装必要工具"
apt-get update
apt-get install -y ca-certificates curl gnupg

log "清理旧的 Docker 软件源配置"
rm -f /etc/apt/sources.list.d/docker.list
rm -f /etc/apt/sources.list.d/docker-ce.list

log "配置 Docker 软件源密钥"
install -m 0755 -d /etc/apt/keyrings
curl -fsSL "${DOCKER_MIRROR}/linux/debian/gpg" \
    -o /etc/apt/keyrings/docker.asc \
    || error_exit "Docker 软件源密钥下载失败"
chmod a+r /etc/apt/keyrings/docker.asc

log "配置 Docker 软件源"
cat > /etc/apt/sources.list.d/docker.list <<EOF
deb [arch=${ARCH} signed-by=/etc/apt/keyrings/docker.asc] ${DOCKER_MIRROR}/linux/debian ${CODENAME} stable
EOF

log "更新软件包索引"
apt-get update

log "安装 Docker Engine、Buildx 和 Compose"
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

log "启动 Docker 服务"
systemctl enable --now docker

if ! systemctl is-active --quiet docker; then
    systemctl status docker --no-pager || true
    error_exit "Docker 服务启动失败，请执行：journalctl -u docker -n 100 --no-pager"
fi

CURRENT_USER="${SUDO_USER:-}"
USER_ADDED_TO_GROUP="no"
if [[ -n "${CURRENT_USER}" && "${CURRENT_USER}" != "root" ]] && id "${CURRENT_USER}" &>/dev/null; then
    log "将用户 ${CURRENT_USER} 加入 docker 用户组"
    usermod -aG docker "${CURRENT_USER}"
    USER_ADDED_TO_GROUP="yes"
fi

echo
echo "========================================"
echo "Docker 安装成功"
echo "========================================"
echo "系统：${DEBIAN_VERSION}"
echo "架构：${ARCH}"
echo "软件源：${SOURCE_NAME}"
echo "$(docker --version)"
echo "$(docker compose version)"
echo "服务状态：$(systemctl is-active docker)"
echo "========================================"

if [[ "${USER_ADDED_TO_GROUP}" == "yes" ]]; then
    echo
    echo "用户 ${CURRENT_USER} 已加入 docker 用户组。"
    echo "请重新登录，或者执行：newgrp docker"
fi

echo
echo "测试 Docker：docker run --rm hello-world"
