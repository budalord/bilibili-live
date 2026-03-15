#!/usr/bin/env bash
# ============================================================
#  一键部署脚本
#  将推流脚本安装到 /opt/bilibili-stream 并注册 systemd 服务
# ============================================================

set -euo pipefail

INSTALL_DIR="/opt/bilibili-stream"
SERVICE_NAME="bilibili-stream"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info() { echo -e "${GREEN}[INFO]${NC} $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; }

# 检查 root 权限
check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "请使用 root 权限运行此脚本: sudo bash install.sh"
        exit 1
    fi
}

# 检查依赖
check_deps() {
    info "检查依赖..."

    local missing=()

    if ! command -v ffmpeg &>/dev/null; then
        missing+=("ffmpeg")
    fi

    if ! command -v curl &>/dev/null; then
        missing+=("curl")
    fi

    if (( ${#missing[@]} > 0 )); then
        error "缺少以下依赖: ${missing[*]}"
        info "请先安装:"
        info "  Ubuntu/Debian: sudo apt update && sudo apt install -y ${missing[*]}"
        info "  CentOS/RHEL:   sudo yum install -y ${missing[*]}"
        exit 1
    fi

    info "依赖检查通过 ✓ (ffmpeg, curl)"
}

# 安装文件
install_files() {
    info "安装文件到 ${INSTALL_DIR}..."

    mkdir -p "${INSTALL_DIR}/lib"
    mkdir -p "${INSTALL_DIR}/logs"

    # 复制脚本文件
    cp "${SCRIPT_DIR}/stream.sh"     "${INSTALL_DIR}/"
    cp "${SCRIPT_DIR}/lib/logger.sh" "${INSTALL_DIR}/lib/"
    cp "${SCRIPT_DIR}/lib/feishu.sh" "${INSTALL_DIR}/lib/"
    cp "${SCRIPT_DIR}/lib/bilibili_api.sh" "${INSTALL_DIR}/lib/"
    cp "${SCRIPT_DIR}/lib/playlist.sh"     "${INSTALL_DIR}/lib/"
    cp "${SCRIPT_DIR}/lib/ffmpeg_push.sh"  "${INSTALL_DIR}/lib/"

    # 如果目标没有 config.sh 才复制（避免覆盖已有配置）
    if [[ ! -f "${INSTALL_DIR}/config.sh" ]]; then
        cp "${SCRIPT_DIR}/config.sh" "${INSTALL_DIR}/"
        warn "已复制默认配置文件，请编辑: ${INSTALL_DIR}/config.sh"
    else
        info "配置文件已存在，跳过覆盖"
    fi

    # 设置权限
    chmod +x "${INSTALL_DIR}/stream.sh"
    chmod 600 "${INSTALL_DIR}/config.sh"  # 配置含密钥，仅 root 可读

    info "文件安装完成 ✓"
}

# 安装 systemd 服务
install_service() {
    info "安装 systemd 服务..."

    cp "${SCRIPT_DIR}/bilibili-stream.service" "/etc/systemd/system/${SERVICE_NAME}.service"
    systemctl daemon-reload

    info "systemd 服务已安装 ✓"
    info ""
    info "管理命令:"
    info "  启动:   systemctl start ${SERVICE_NAME}"
    info "  停止:   systemctl stop ${SERVICE_NAME}"
    info "  状态:   systemctl status ${SERVICE_NAME}"
    info "  日志:   journalctl -u ${SERVICE_NAME} -f"
    info "  开机启动: systemctl enable ${SERVICE_NAME}"
}

# 主逻辑
main() {
    echo "=========================================="
    echo "  B站推流脚本 - 一键部署"
    echo "=========================================="

    check_root
    check_deps
    install_files
    install_service

    echo ""
    echo "=========================================="
    info "部署完成！"
    echo "=========================================="
    echo ""
    warn "下一步操作:"
    echo "  1. 编辑配置:  vim ${INSTALL_DIR}/config.sh"
    echo "     → 填入 ROOM_ID, CSRF_TOKEN, VIDEO_DIR"
    echo "     → 选填 FEISHU_WEBHOOK_URL"
    echo ""
    echo "  2. 准备视频:  mkdir -p /data/videos && cp *.mp4 /data/videos/"
    echo ""
    echo "  3. 测试配置:  bash ${INSTALL_DIR}/stream.sh --dry-run"
    echo ""
    echo "  4. 启动服务:  systemctl start ${SERVICE_NAME}"
    echo "     开机自启:  systemctl enable ${SERVICE_NAME}"
    echo ""
}

main "$@"
