#!/usr/bin/env bash
# ============================================================
#  B站推流脚本 - 主入口（最终版）
#
#  功能：
#    - 通过 B 站 API 自动开播 & 获取推流码
#    - ffmpeg concat demuxer 无缝循环推流
#    - 断线自动重连 + 指数退避
#    - 日志记录 + 飞书告警
#
#  用法:
#    bash stream.sh              # 正常启动
#    bash stream.sh --dry-run    # 仅验证配置
#    bash stream.sh --manual     # 手动模式（不调用 API）
# ============================================================

set -uo pipefail

# ---------- 定位脚本自身目录 ----------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------- 加载配置 ----------
CONFIG_FILE="${SCRIPT_DIR}/config.sh"
if [[ ! -f "${CONFIG_FILE}" ]]; then
    echo "[FATAL] 配置文件不存在: ${CONFIG_FILE}"
    exit 1
fi
# shellcheck source=config.sh
source "${CONFIG_FILE}"

# ---------- 加载子模块 ----------
source "${SCRIPT_DIR}/lib/logger.sh"
source "${SCRIPT_DIR}/lib/feishu.sh"
source "${SCRIPT_DIR}/lib/bilibili_api.sh"
source "${SCRIPT_DIR}/lib/playlist.sh"
source "${SCRIPT_DIR}/lib/ffmpeg_push.sh"

# ---------- 全局变量 ----------
DRY_RUN=false
RUNNING=true

# ---------- 解析命令行参数 ----------
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            --manual)
                AUTO_START_LIVE="false"
                shift
                ;;
            --help|-h)
                echo "用法: bash stream.sh [选项]"
                echo ""
                echo "选项:"
                echo "  --dry-run    仅验证配置和播放列表，不推流"
                echo "  --manual     手动模式，不调用 B 站 API（需在 config.sh 中填 RTMP_URL 和 STREAM_KEY）"
                echo "  --help, -h   显示此帮助信息"
                exit 0
                ;;
            *)
                echo "[WARN] 未知参数: $1"
                shift
                ;;
        esac
    done
}

# ---------- 环境检查 ----------
check_environment() {
    log_info "=========================================="
    log_info "  B站 24 小时推流脚本 (最终版)"
    log_info "=========================================="
    log_info "脚本目录: ${SCRIPT_DIR}"
    log_info "视频目录: ${VIDEO_DIR}"
    log_info "编码模式: ${ENCODE_MODE:-copy}"
    log_info "自动开播: ${AUTO_START_LIVE}"
    log_info "日志目录: ${LOG_DIR}"

    # 检查 ffmpeg
    if ! command -v ffmpeg &>/dev/null; then
        log_error "未检测到 ffmpeg，请先安装"
        log_error "  Ubuntu/Debian: sudo apt install ffmpeg"
        log_error "  CentOS/RHEL:   sudo yum install ffmpeg"
        send_feishu_alert "ERROR" "环境检查失败" "未安装 ffmpeg"
        exit 1
    fi
    local ffmpeg_version
    ffmpeg_version="$(ffmpeg -version 2>/dev/null | head -1)"
    log_info "ffmpeg: ${ffmpeg_version}"

    # 检查 curl
    if ! command -v curl &>/dev/null; then
        log_error "未检测到 curl，请先安装"
        send_feishu_alert "ERROR" "环境检查失败" "未安装 curl"
        exit 1
    fi

    # 检查视频目录
    if [[ ! -d "${VIDEO_DIR}" ]]; then
        log_error "视频目录不存在: ${VIDEO_DIR}"
        send_feishu_alert "ERROR" "配置错误" "视频目录不存在: ${VIDEO_DIR}"
        exit 1
    fi

    # 检查凭据
    if [[ "${AUTO_START_LIVE}" == "true" ]]; then
        if [[ -z "${ROOM_ID}" ]]; then
            log_error "ROOM_ID 未配置"
            exit 1
        fi
        if [[ -z "${CSRF_TOKEN}" ]]; then
            log_error "CSRF_TOKEN 未配置"
            exit 1
        fi
    else
        if [[ -z "${RTMP_URL}" || -z "${STREAM_KEY}" ]]; then
            log_error "手动模式下 RTMP_URL 和 STREAM_KEY 必须填写"
            exit 1
        fi
    fi

    log_info "环境检查通过 ✓"
}

# ---------- 信号处理：优雅退出 ----------
cleanup() {
    RUNNING=false
    log_info "收到退出信号，正在优雅退出..."

    # 终止 ffmpeg
    pkill -P $$ ffmpeg 2>/dev/null || true
    sleep 1

    # 关播
    if [[ "${AUTO_START_LIVE}" == "true" && -n "${ROOM_ID}" ]]; then
        stop_live
    fi

    log_info "推流脚本已停止"
    send_feishu_alert "INFO" "推流脚本已停止" "收到终止信号，脚本已优雅退出"
    exit 0
}

trap cleanup SIGINT SIGTERM SIGHUP

# ---------- 主逻辑 ----------
main() {
    parse_args "$@"
    check_environment

    # 清理旧日志
    cleanup_old_logs

    # 构建播放列表
    if ! build_playlist; then
        log_error "无法构建播放列表，脚本退出"
        exit 1
    fi

    # Dry-run 模式
    if [[ "${DRY_RUN}" == "true" ]]; then
        log_info "=== DRY-RUN 模式 ==="
        print_playlist

        if [[ "${AUTO_START_LIVE}" == "true" ]]; then
            log_info "API 开播测试..."
            local status
            status=$(get_live_info)
            log_info "当前直播状态: ${status}"
        else
            log_info "手动模式，推流地址: ${RTMP_URL}"
        fi

        log_info "配置验证完成，退出"
        exit 0
    fi

    # === 正式推流 ===

    # 1. 开播 & 获取推流码
    if [[ "${AUTO_START_LIVE}" == "true" ]]; then
        if ! start_live_with_retry; then
            log_error "无法开播，脚本退出"
            exit 1
        fi
    fi

    log_info "推流地址: ${RTMP_URL}"
    log_info "开始循环推流..."
    send_feishu_alert "INFO" "推流脚本已启动" \
        "房间: ${ROOM_ID:-手动模式}\n编码: ${ENCODE_MODE:-copy}\n视频目录: ${VIDEO_DIR}"

    # 2. 启动推流（内部包含重连循环）
    start_streaming "${PLAYLIST_FILE}"
    local result=$?

    # 3. 如果推流函数返回，说明遇到了无法恢复的错误
    if (( result != 0 )); then
        log_error "推流终止，无法恢复"
        send_feishu_alert "ERROR" "推流脚本终止" "遇到无法恢复的错误，脚本已退出"
    fi

    # 清理
    if [[ "${AUTO_START_LIVE}" == "true" ]]; then
        stop_live
    fi
}

# ---------- 启动 ----------
main "$@"
