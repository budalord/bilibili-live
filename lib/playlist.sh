#!/usr/bin/env bash
# ============================================================
#  视频轮播模块（最终版）
#  生成 ffmpeg concat demuxer 格式的播放列表文件
# ============================================================

# 播放列表文件路径
PLAYLIST_FILE=""

# 构建播放列表
# 扫描 VIDEO_DIR 下匹配 VIDEO_EXTENSIONS 的文件
# 生成 ffmpeg concat demuxer 格式文件
build_playlist() {
    local video_dir="${VIDEO_DIR:-.}"
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    PLAYLIST_FILE="${script_dir}/playlist.txt"

    if [[ ! -d "${video_dir}" ]]; then
        log_error "视频目录不存在: ${video_dir}"
        send_feishu_alert "ERROR" "视频目录不存在" "目录路径: ${video_dir}"
        return 1
    fi

    local extensions="${VIDEO_EXTENSIONS:-mp4|flv|mkv|avi|ts}"

    # 扫描视频文件
    local -a files=()
    while IFS= read -r -d '' file; do
        files+=("${file}")
    done < <(find "${video_dir}" -type f -regextype posix-extended \
        -iregex ".*\.(${extensions})" -print0 2>/dev/null | sort -z)

    local count=${#files[@]}

    if (( count == 0 )); then
        log_error "播放列表为空，未在 ${video_dir} 中找到视频文件"
        send_feishu_alert "ERROR" "播放列表为空" "目录: ${video_dir}\n后缀: ${extensions}"
        return 1
    fi

    # 随机打乱（如果启用）
    if [[ "${SHUFFLE}" == "true" ]]; then
        local i j tmp
        for (( i = count - 1; i > 0; i-- )); do
            j=$(( RANDOM % (i + 1) ))
            tmp="${files[$i]}"
            files[$i]="${files[$j]}"
            files[$j]="${tmp}"
        done
        log_info "播放列表已随机打乱"
    fi

    # 写入 concat demuxer 格式文件
    # 格式：file '/path/to/video.mp4'
    > "${PLAYLIST_FILE}"  # 清空文件
    for video in "${files[@]}"; do
        # 转义单引号
        local escaped="${video//\'/\'\\\'\'}"
        echo "file '${escaped}'" >> "${PLAYLIST_FILE}"
    done

    log_info "播放列表构建完成，共 ${count} 个视频文件 → ${PLAYLIST_FILE}"

    # 打印列表摘要
    local i=1
    for video in "${files[@]}"; do
        log_info "  [${i}/${count}] $(basename "${video}")"
        i=$(( i + 1 ))
    done

    return 0
}

# 打印当前播放列表（dry-run 用）
print_playlist() {
    if [[ ! -f "${PLAYLIST_FILE}" ]]; then
        echo "播放列表文件不存在"
        return 1
    fi

    local count
    count=$(wc -l < "${PLAYLIST_FILE}")

    echo "=========================================="
    echo "  播放列表 (共 ${count} 个文件)"
    echo "  格式: ffmpeg concat demuxer"
    echo "  文件: ${PLAYLIST_FILE}"
    echo "=========================================="
    cat "${PLAYLIST_FILE}"
    echo "=========================================="
}
