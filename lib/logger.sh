#!/usr/bin/env bash
# ============================================================
#  日志模块
#  提供 log_info / log_warn / log_error 三级日志函数
#  按天滚动，自动清理过期日志
# ============================================================

# 确保日志目录存在
_ensure_log_dir() {
    [[ -d "${LOG_DIR}" ]] || mkdir -p "${LOG_DIR}"
}

# 获取当天日志文件路径
_log_file() {
    _ensure_log_dir
    echo "${LOG_DIR}/stream_$(date '+%Y-%m-%d').log"
}

# 通用日志写入
# 用法: _log <LEVEL> <message>
_log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    local line="[${timestamp}] [${level}] ${message}"

    # 同时输出到终端和日志文件
    echo "${line}" | tee -a "$(_log_file)"
}

log_info() {
    _log "INFO" "$@"
}

log_warn() {
    _log "WARN" "$@"
}

log_error() {
    _log "ERROR" "$@"
}

# 清理过期日志
# 用法: cleanup_old_logs
cleanup_old_logs() {
    _ensure_log_dir
    local retain_days="${LOG_RETAIN_DAYS:-7}"
    log_info "清理 ${retain_days} 天前的旧日志..."
    find "${LOG_DIR}" -name "stream_*.log" -type f -mtime "+${retain_days}" -delete 2>/dev/null
    log_info "旧日志清理完成"
}

# 获取最近 N 行错误日志（用于告警摘要）
# 用法: get_recent_errors [行数]
get_recent_errors() {
    local count="${1:-5}"
    local log_file
    log_file="$(_log_file)"
    if [[ -f "${log_file}" ]]; then
        grep "\[ERROR\]" "${log_file}" | tail -n "${count}"
    fi
}
