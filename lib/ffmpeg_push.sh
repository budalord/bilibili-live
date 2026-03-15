#!/usr/bin/env bash
# ============================================================
#  ffmpeg 推流模块（最终版）
#  使用 concat demuxer + 原生重连参数，解决断流问题
# ============================================================

# 连续失败计数
_FAIL_COUNT=0

# 重置失败计数
reset_fail_count() {
    _FAIL_COUNT=0
}

# 计算退避等待时间
_calc_backoff() {
    local base_delay="${SCRIPT_RECONNECT_DELAY:-10}"
    local max_retries="${MAX_SCRIPT_RECONNECT_RETRIES:-50}"
    local max_backoff="${MAX_BACKOFF:-300}"

    if (( _FAIL_COUNT <= max_retries )); then
        echo "${base_delay}"
    else
        local exp=$(( _FAIL_COUNT - max_retries ))
        # 防止 exp 过大导致溢出
        if (( exp > 10 )); then exp=10; fi
        local wait=$(( base_delay * (1 << exp) ))
        if (( wait > max_backoff )); then
            wait=${max_backoff}
        fi
        echo "${wait}"
    fi
}

# 构建 ffmpeg 命令
# 返回命令数组（通过全局变量 FFMPEG_CMD）
build_ffmpeg_cmd() {
    local playlist_file="$1"
    local rtmp_target="${RTMP_URL}${STREAM_KEY}"

    FFMPEG_CMD=(
        ffmpeg
        # === 全局超时参数 ===
        -rw_timeout "${RW_TIMEOUT:-15000000}"  # I/O 超时 15 秒，防止连接卡死
        # === 输入参数 ===
        -re                                    # 按原速读取（模拟实时流）
        -f concat                              # 使用 concat demuxer
        -safe 0                                # 允许绝对路径
        -stream_loop -1                        # 无限循环播放列表
        -i "${playlist_file}"                  # 输入播放列表
    )

    # === 编码参数 ===
    if [[ "${ENCODE_MODE}" == "transcode" ]]; then
        # 转码模式（仅在视频格式不兼容时使用）
        FFMPEG_CMD+=(
            -c:v "${VIDEO_CODEC:-libx264}"
            -preset "${VIDEO_PRESET:-veryfast}"
            -b:v "${VIDEO_BITRATE:-2500k}"
            -maxrate "${VIDEO_MAXRATE:-2500k}"
            -bufsize "${VIDEO_BUFSIZE:-5000k}"
            -g 50
            -c:a "${AUDIO_CODEC:-aac}"
            -b:a "${AUDIO_BITRATE:-128k}"
            -ar "${AUDIO_SAMPLERATE:-44100}"
        )
    else
        # 直推模式（推荐，CPU 占用极低）
        FFMPEG_CMD+=(
            -c copy
        )
    fi

    # === 输出参数 ===
    FFMPEG_CMD+=(
        -f flv                                 # FLV 格式（RTMP 需要）
        -flvflags no_duration_filesize          # 避免 duration 问题
    )

    # === 推流地址 ===
    FFMPEG_CMD+=("${rtmp_target}")
}

# 启动推流
# 返回 ffmpeg 的退出码
do_push() {
    local playlist_file="$1"

    build_ffmpeg_cmd "${playlist_file}"

    # 日志文件（stderr 直接写入，不用 PIPE，避免缓冲区塞满！）
    local log_file
    log_file="$(_log_file)"

    log_info "ffmpeg 启动命令:"
    log_info "  ${FFMPEG_CMD[*]}"

    # 执行 ffmpeg
    # 关键：stderr 追加到日志文件，不使用 PIPE
    "${FFMPEG_CMD[@]}" >> "${log_file}" 2>&1
    local exit_code=$?

    return ${exit_code}
}

# 主推流函数（带重连）
# 返回: 0 = 正常退出, 1 = 需要重建播放列表
start_streaming() {
    local playlist_file="$1"

    log_info "========================================"
    log_info "  开始推流 (concat demuxer + 无限循环)"
    log_info "  编码模式: ${ENCODE_MODE:-copy}"
    log_info "========================================"

    while true; do
        do_push "${playlist_file}"
        local exit_code=$?

        if (( exit_code == 0 )); then
            # ffmpeg 正常退出（不应发生在 -stream_loop -1 下）
            log_warn "ffmpeg 正常退出 (code=0)，这不应该发生在无限循环模式下"
            reset_fail_count
            return 0
        fi

        # 异常退出
        _FAIL_COUNT=$(( _FAIL_COUNT + 1 ))
        local wait_time
        wait_time="$(_calc_backoff)"

        log_error "ffmpeg 异常退出 (code=${exit_code}, 连续失败=${_FAIL_COUNT})"

        local max_retries="${MAX_SCRIPT_RECONNECT_RETRIES:-50}"
        if (( _FAIL_COUNT > max_retries )); then
            send_feishu_alert "ERROR" "推流持续失败 - 指数退避" \
                "退出码: ${exit_code}\n连续失败: ${_FAIL_COUNT} 次\n等待: ${wait_time} 秒"
            log_error "连续失败 ${_FAIL_COUNT} 次，指数退避等待 ${wait_time} 秒..."
        else
            send_feishu_alert "ERROR" "推流中断 - 正在重连" \
                "退出码: ${exit_code}\n连续失败: ${_FAIL_COUNT} 次\n将在 ${wait_time} 秒后重连"
            log_warn "等待 ${wait_time} 秒后重连..."
        fi

        sleep "${wait_time}"

        # 重连前检查推流码是否仍有效（如果用了 API 开播）
        if [[ "${AUTO_START_LIVE}" == "true" ]]; then
            log_info "重连前重新获取推流码..."
            if ! start_live_with_retry; then
                log_error "无法获取推流码，退出推流循环"
                return 1
            fi
            # 重新构建命令（推流地址可能变了）
        fi

        log_info "重新启动 ffmpeg..."
    done
}
