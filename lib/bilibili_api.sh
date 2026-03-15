#!/usr/bin/env bash
# ============================================================
#  B站直播 API 模块
#  通过 B 站 API 自动开播、获取推流码、关播
#  移植自用户之前的 Python 脚本逻辑
# ============================================================

# B 站 API 基础地址
_BILI_API_BASE="https://api.live.bilibili.com"

# 构建请求用的 Cookie 头
_build_cookie_header() {
    local cookies="bili_jct=${CSRF_TOKEN}"
    if [[ -n "${BILIBILI_COOKIES}" ]]; then
        cookies="${BILIBILI_COOKIES}"
    fi
    echo "${cookies}"
}

# 获取直播间信息
# 返回 0 = 成功, 1 = 失败
get_live_info() {
    local url="${_BILI_API_BASE}/room/v1/Room/get_info?room_id=${ROOM_ID}"

    local response
    response=$(curl -s --max-time 10 \
        -H "Cookie: $(_build_cookie_header)" \
        "${url}" 2>/dev/null)

    if [[ -z "${response}" ]]; then
        log_error "获取直播间信息失败: 请求超时"
        return 1
    fi

    # 解析 JSON（使用 grep + sed 实现轻量解析，避免依赖 jq）
    local code
    code=$(echo "${response}" | grep -o '"code":[0-9]*' | head -1 | grep -o '[0-9]*')

    if [[ "${code}" == "0" ]]; then
        # 提取直播状态: 0=未开播, 1=直播中, 2=轮播中
        local live_status
        live_status=$(echo "${response}" | grep -o '"live_status":[0-9]*' | head -1 | grep -o '[0-9]*$')
        log_info "直播间 ${ROOM_ID} 状态: ${live_status} (0=未开播, 1=直播中, 2=轮播中)"
        echo "${live_status}"
        return 0
    else
        local message
        message=$(echo "${response}" | grep -o '"message":"[^"]*"' | head -1 | sed 's/"message":"//;s/"$//')
        log_error "获取直播间信息失败: ${message:-未知错误}"
        return 1
    fi
}

# 开始直播并获取推流码
# 成功时设置全局变量 RTMP_URL 和 STREAM_KEY
# 返回 0 = 成功, 1 = 失败
start_live() {
    local title="${LIVE_TITLE:-24小时直播}"
    local area="${AREA_V2:-371}"

    log_info "正在开播... (房间: ${ROOM_ID}, 分区: ${area}, 标题: ${title})"

    local response
    response=$(curl -s --max-time 10 \
        -X POST \
        -H "Content-Type: application/x-www-form-urlencoded; charset=UTF-8" \
        -H "Referer: https://live.bilibili.com/${ROOM_ID}" \
        -H "User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36" \
        -H "Cookie: $(_build_cookie_header)" \
        -d "room_id=${ROOM_ID}&platform=pc&area_v2=${area}&csrf_token=${CSRF_TOKEN}&csrf=${CSRF_TOKEN}" \
        "${_BILI_API_BASE}/room/v1/Room/startLive" 2>/dev/null)

    if [[ -z "${response}" ]]; then
        log_error "开播请求超时"
        return 1
    fi

    local code
    code=$(echo "${response}" | grep -o '"code":[0-9-]*' | head -1 | grep -o '[0-9-]*$')

    if [[ "${code}" == "0" ]]; then
        # 提取 RTMP 地址和推流码
        # addr 格式: rtmp://live-push.bilivideo.com/live-bvc/
        local addr
        addr=$(echo "${response}" | grep -o '"addr":"[^"]*"' | head -1 | sed 's/"addr":"//;s/"$//')
        # code 格式: ?streamname=live_xxx&key=xxx...
        local stream_code
        stream_code=$(echo "${response}" | grep -o '"code":"[^"]*"' | tail -1 | sed 's/"code":"//;s/"$//')

        if [[ -n "${addr}" && -n "${stream_code}" ]]; then
            RTMP_URL="${addr}"
            STREAM_KEY="${stream_code}"
            log_info "开播成功！"
            log_info "RTMP 服务器: ${RTMP_URL}"
            log_info "推流码: ${STREAM_KEY:0:20}... (已截断)"
            return 0
        else
            log_error "开播成功但未获取到推流信息"
            log_error "API 响应: ${response:0:200}"
            return 1
        fi
    else
        local message
        message=$(echo "${response}" | grep -o '"message":"[^"]*"' | head -1 | sed 's/"message":"//;s/"$//')
        log_error "开播失败 (code=${code}): ${message:-未知错误}"
        return 1
    fi
}

# 带重试的开播
# 返回 0 = 成功, 1 = 所有重试均失败
start_live_with_retry() {
    local max_retries="${START_LIVE_MAX_RETRIES:-10}"
    local retry_delay="${START_LIVE_RETRY_DELAY:-30}"

    for (( i = 1; i <= max_retries; i++ )); do
        if start_live; then
            return 0
        fi

        if (( i < max_retries )); then
            log_warn "开播失败，${retry_delay} 秒后第 ${i}/${max_retries} 次重试..."
            send_feishu_alert "WARN" "开播失败 - 正在重试" \
                "房间: ${ROOM_ID}\n重试: ${i}/${max_retries}\n下次重试: ${retry_delay} 秒后"
            sleep "${retry_delay}"
        fi
    done

    log_error "开播失败，已达最大重试次数 ${max_retries}"
    send_feishu_alert "ERROR" "开播失败 - 停止重试" \
        "房间: ${ROOM_ID}\n已重试 ${max_retries} 次\n请手动检查 B 站账号状态"
    return 1
}

# 停止直播
# 返回 0 = 成功, 1 = 失败
stop_live() {
    log_info "正在关播..."

    local response
    response=$(curl -s --max-time 10 \
        -X POST \
        -H "Content-Type: application/x-www-form-urlencoded; charset=UTF-8" \
        -H "Referer: https://live.bilibili.com/${ROOM_ID}" \
        -H "Cookie: $(_build_cookie_header)" \
        -d "room_id=${ROOM_ID}&csrf_token=${CSRF_TOKEN}&csrf=${CSRF_TOKEN}" \
        "${_BILI_API_BASE}/room/v1/Room/stopLive" 2>/dev/null)

    local code
    code=$(echo "${response}" | grep -o '"code":[0-9-]*' | head -1 | grep -o '[0-9-]*$')

    if [[ "${code}" == "0" ]]; then
        log_info "关播成功"
        return 0
    else
        local message
        message=$(echo "${response}" | grep -o '"message":"[^"]*"' | head -1 | sed 's/"message":"//;s/"$//')
        log_warn "关播失败: ${message:-未知错误}"
        return 1
    fi
}
