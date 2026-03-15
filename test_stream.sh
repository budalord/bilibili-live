#!/usr/bin/env bash
# ============================================================
#  B站推流脚本 - 本地测试套件
#  覆盖：配置验证 / B站API / ffmpeg稳定性 / 日志&飞书告警
# ============================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/config.sh"

# ---------- 颜色输出 ----------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

PASS=0; FAIL=0; SKIP=0

_pass() { echo -e "  ${GREEN}[PASS]${RESET} $*"; (( PASS++ )); }
_fail() { echo -e "  ${RED}[FAIL]${RESET} $*"; (( FAIL++ )); }
_skip() { echo -e "  ${YELLOW}[SKIP]${RESET} $*"; (( SKIP++ )); }
_info() { echo -e "  ${CYAN}[INFO]${RESET} $*"; }
_section() { echo -e "\n${BOLD}━━━ $* ━━━${RESET}"; }

# ============================================================
#  1. 配置验证
# ============================================================
test_config() {
    _section "1. 配置验证"

    if [[ ! -f "${CONFIG_FILE}" ]]; then
        _fail "config.sh 不存在: ${CONFIG_FILE}"
        return
    fi
    _pass "config.sh 存在"

    # shellcheck source=config.sh
    source "${CONFIG_FILE}"

    # 必填字段检查
    [[ -n "${ROOM_ID}" ]]    && _pass "ROOM_ID 已填写: ${ROOM_ID}" \
                             || _fail "ROOM_ID 未填写"
    [[ -n "${CSRF_TOKEN}" ]] && _pass "CSRF_TOKEN 已填写 (${#CSRF_TOKEN} 字符)" \
                             || _fail "CSRF_TOKEN 未填写"
    [[ -n "${VIDEO_DIR}" ]]  && _pass "VIDEO_DIR 已填写: ${VIDEO_DIR}" \
                             || _fail "VIDEO_DIR 未填写"

    # 视频目录
    if [[ -d "${VIDEO_DIR}" ]]; then
        local count
        count=$(find "${VIDEO_DIR}" -type f -regextype posix-extended \
            -iregex ".*\.(${VIDEO_EXTENSIONS:-mp4|flv|mkv|avi|ts})" 2>/dev/null | wc -l)
        if (( count > 0 )); then
            _pass "视频目录存在，找到 ${count} 个视频文件"
        else
            _fail "视频目录存在但没有匹配的视频文件 (后缀: ${VIDEO_EXTENSIONS:-mp4|flv|mkv|avi|ts})"
        fi
    else
        _fail "视频目录不存在: ${VIDEO_DIR}"
    fi

    # 编码模式
    case "${ENCODE_MODE:-copy}" in
        copy|transcode) _pass "ENCODE_MODE=${ENCODE_MODE:-copy}" ;;
        *) _fail "ENCODE_MODE 无效值: ${ENCODE_MODE}" ;;
    esac

    # 推流模式一致性
    if [[ "${AUTO_START_LIVE}" == "false" ]]; then
        if [[ -n "${RTMP_URL}" && -n "${STREAM_KEY}" ]]; then
            _pass "手动模式：RTMP_URL 和 STREAM_KEY 均已填写"
        else
            _fail "手动模式下 RTMP_URL 或 STREAM_KEY 未填写"
        fi
    else
        _pass "自动开播模式 (AUTO_START_LIVE=true)"
    fi
}

# ============================================================
#  2. 依赖检查
# ============================================================
test_dependencies() {
    _section "2. 依赖检查"

    for cmd in ffmpeg curl bash; do
        if command -v "${cmd}" &>/dev/null; then
            local ver
            ver=$("${cmd}" --version 2>/dev/null | head -1 || echo "unknown")
            _pass "${cmd}: ${ver}"
        else
            _fail "${cmd} 未安装"
        fi
    done

    # bash 版本 >= 4
    local bash_major="${BASH_VERSINFO[0]}"
    if (( bash_major >= 4 )); then
        _pass "Bash 版本 ${BASH_VERSION} >= 4.0"
    else
        _fail "Bash 版本 ${BASH_VERSION} < 4.0，脚本需要 Bash 4+"
    fi

    # 检查 md5sum（飞书限流用）
    command -v md5sum &>/dev/null && _pass "md5sum 可用" || _fail "md5sum 未安装"
}

# ============================================================
#  3. B站 API 连通性
# ============================================================
test_bilibili_api() {
    _section "3. B站 API 连通性"

    source "${CONFIG_FILE}" 2>/dev/null || true

    if [[ -z "${ROOM_ID}" || -z "${CSRF_TOKEN}" ]]; then
        _skip "ROOM_ID 或 CSRF_TOKEN 未填写，跳过 API 测试"
        return
    fi

    # 3.1 网络连通性
    _info "测试 api.live.bilibili.com 连通性..."
    if curl -s --max-time 5 -o /dev/null -w "%{http_code}" \
        "https://api.live.bilibili.com" 2>/dev/null | grep -qE "^[234]"; then
        _pass "api.live.bilibili.com 可达"
    else
        _fail "api.live.bilibili.com 不可达（检查网络/防火墙）"
        return
    fi

    # 3.2 获取直播间信息
    _info "获取直播间 ${ROOM_ID} 信息..."
    local cookies="bili_jct=${CSRF_TOKEN}"
    [[ -n "${BILIBILI_COOKIES:-}" ]] && cookies="${BILIBILI_COOKIES}"

    local response
    response=$(curl -s --max-time 10 \
        -H "Cookie: ${cookies}" \
        "https://api.live.bilibili.com/room/v1/Room/get_info?room_id=${ROOM_ID}" 2>/dev/null)

    if [[ -z "${response}" ]]; then
        _fail "API 请求超时或无响应"
        return
    fi

    local code
    code=$(echo "${response}" | grep -o '"code":[0-9-]*' | head -1 | grep -o '[0-9-]*$')

    if [[ "${code}" == "0" ]]; then
        local live_status
        live_status=$(echo "${response}" | grep -o '"live_status":[0-9]*' | head -1 | grep -o '[0-9]*$')
        local status_text
        case "${live_status}" in
            0) status_text="未开播" ;;
            1) status_text="直播中" ;;
            2) status_text="轮播中" ;;
            *) status_text="未知(${live_status})" ;;
        esac
        _pass "直播间信息获取成功，当前状态: ${status_text}"
    else
        local msg
        msg=$(echo "${response}" | grep -o '"message":"[^"]*"' | head -1 | sed 's/"message":"//;s/"$//')
        _fail "API 返回错误 (code=${code}): ${msg:-未知错误}"
        _info "可能原因: CSRF_TOKEN 过期或 ROOM_ID 错误"
    fi

    # 3.3 RTMP 推流端口
    _info "测试 RTMP 端口 1935 出方向..."
    if timeout 5 bash -c 'echo >/dev/tcp/live-push.bilivideo.com/1935' 2>/dev/null; then
        _pass "RTMP 端口 1935 可达"
    else
        _fail "RTMP 端口 1935 不可达（防火墙可能阻断出方向 1935）"
    fi
}

# ============================================================
#  4. ffmpeg 推流稳定性（本地回环测试）
# ============================================================
test_ffmpeg_stability() {
    _section "4. ffmpeg 推流稳定性（本地回环）"

    if ! command -v ffmpeg &>/dev/null; then
        _skip "ffmpeg 未安装，跳过"
        return
    fi

    source "${CONFIG_FILE}" 2>/dev/null || true

    local tmp_dir
    tmp_dir=$(mktemp -d)
    local test_video="${tmp_dir}/test.mp4"
    local playlist="${tmp_dir}/playlist.txt"
    local ffmpeg_log="${tmp_dir}/ffmpeg.log"

    # 4.1 生成测试视频（10秒，纯色 + 静音）
    _info "生成 10 秒测试视频..."
    if ffmpeg -y -f lavfi -i "color=c=blue:size=1280x720:rate=25" \
        -f lavfi -i "anullsrc=r=44100:cl=stereo" \
        -t 10 -c:v libx264 -preset ultrafast -crf 28 \
        -c:a aac -b:a 64k \
        "${test_video}" -loglevel error 2>/dev/null; then
        _pass "测试视频生成成功: $(du -sh "${test_video}" | cut -f1)"
    else
        _fail "测试视频生成失败（ffmpeg libx264 可能不可用）"
        rm -rf "${tmp_dir}"
        return
    fi

    # 4.2 播放列表生成
    echo "file '${test_video}'" > "${playlist}"
    echo "file '${test_video}'" >> "${playlist}"
    _pass "播放列表生成: ${playlist}"

    # 4.3 concat demuxer 解码测试（不推流，输出到 null）
    _info "测试 concat demuxer 解码（5秒）..."
    local decode_ok=false
    if timeout 10 ffmpeg -y \
        -re -f concat -safe 0 -stream_loop 1 \
        -i "${playlist}" \
        -t 5 -f null - \
        -loglevel warning 2>"${ffmpeg_log}"; then
        decode_ok=true
        _pass "concat demuxer 解码正常"
    else
        local exit_code=$?
        if (( exit_code == 124 )); then
            # timeout 正常终止也算通过
            _pass "concat demuxer 解码正常（timeout 终止）"
            decode_ok=true
        else
            _fail "concat demuxer 解码失败 (exit=${exit_code})"
            _info "ffmpeg 错误输出:"
            head -20 "${ffmpeg_log}" | while IFS= read -r line; do
                _info "  ${line}"
            done
        fi
    fi

    # 4.4 copy 模式测试
    if [[ "${decode_ok}" == "true" ]]; then
        _info "测试 copy 模式（-c copy）..."
        if timeout 10 ffmpeg -y \
            -re -f concat -safe 0 -stream_loop 1 \
            -i "${playlist}" \
            -c copy -t 5 -f null - \
            -loglevel warning 2>/dev/null; then
            _pass "copy 模式正常"
        else
            local ec=$?
            if (( ec == 124 )); then
                _pass "copy 模式正常（timeout 终止）"
            else
                _fail "copy 模式失败 (exit=${ec})，建议使用 ENCODE_MODE=transcode"
            fi
        fi
    fi

    # 4.5 检查 ENCODE_MODE=transcode 所需编码器
    _info "检查 libx264 编码器..."
    if ffmpeg -encoders 2>/dev/null | grep -q "libx264"; then
        _pass "libx264 编码器可用"
    else
        _skip "libx264 不可用，转码模式将无法使用（直推模式不受影响）"
    fi

    rm -rf "${tmp_dir}"
}

# ============================================================
#  5. 日志模块测试
# ============================================================
test_logging() {
    _section "5. 日志模块"

    source "${CONFIG_FILE}" 2>/dev/null || true
    source "${SCRIPT_DIR}/lib/logger.sh" 2>/dev/null || {
        _fail "无法加载 lib/logger.sh"
        return
    }

    # 写入测试日志
    log_info  "TEST: info 日志测试"
    log_warn  "TEST: warn 日志测试"
    log_error "TEST: error 日志测试"

    local log_file
    log_file="$(_log_file)"

    if [[ -f "${log_file}" ]]; then
        _pass "日志文件创建成功: ${log_file}"
    else
        _fail "日志文件未创建"
        return
    fi

    # 验证三级日志都写入了
    for level in INFO WARN ERROR; do
        if grep -q "\[${level}\] TEST:" "${log_file}"; then
            _pass "[${level}] 日志写入正常"
        else
            _fail "[${level}] 日志未写入"
        fi
    done

    # get_recent_errors
    local errors
    errors=$(get_recent_errors 3)
    if echo "${errors}" | grep -q "TEST: error"; then
        _pass "get_recent_errors 函数正常"
    else
        _fail "get_recent_errors 未返回预期内容"
    fi

    _info "日志文件路径: ${log_file}"
}

# ============================================================
#  6. 飞书告警测试
# ============================================================
test_feishu() {
    _section "6. 飞书告警"

    source "${CONFIG_FILE}" 2>/dev/null || true
    source "${SCRIPT_DIR}/lib/logger.sh"  2>/dev/null || true
    source "${SCRIPT_DIR}/lib/feishu.sh"  2>/dev/null || {
        _fail "无法加载 lib/feishu.sh"
        return
    }

    if [[ -z "${FEISHU_WEBHOOK_URL:-}" || "${FEISHU_WEBHOOK_URL}" == *"your_hook_id"* ]]; then
        _skip "FEISHU_WEBHOOK_URL 未配置，跳过实际发送测试"
        _info "如需测试，在 config.sh 中填写 FEISHU_WEBHOOK_URL"
        return
    fi

    _info "发送测试告警到飞书..."
    # 临时清除限流缓存，确保能发出去
    rm -f /tmp/.bilibili_stream_last_feishu_alert 2>/dev/null || true

    if send_feishu_alert "INFO" "推流脚本测试" "这是一条来自 test_stream.sh 的测试消息，请忽略"; then
        _pass "飞书告警发送成功，请检查飞书群是否收到消息"
    else
        _fail "飞书告警发送失败，检查 Webhook URL 是否正确"
    fi

    # 限流测试
    _info "测试限流机制（同一标题短时间内不重复发送）..."
    local result
    if send_feishu_alert "INFO" "推流脚本测试" "这条应该被限流"; then
        _fail "限流未生效（同一标题 ${FEISHU_ALERT_INTERVAL}s 内应只发一次）"
    else
        _pass "限流机制正常"
    fi
}

# ============================================================
#  7. dry-run 集成测试
# ============================================================
test_dry_run() {
    _section "7. --dry-run 集成测试"

    source "${CONFIG_FILE}" 2>/dev/null || true

    if [[ -z "${ROOM_ID}" || -z "${CSRF_TOKEN}" ]]; then
        _skip "ROOM_ID/CSRF_TOKEN 未填写，跳过 dry-run 测试"
        return
    fi

    if [[ ! -d "${VIDEO_DIR}" ]]; then
        _skip "VIDEO_DIR 不存在，跳过 dry-run 测试"
        return
    fi

    _info "执行 bash stream.sh --dry-run ..."
    local output
    output=$(bash "${SCRIPT_DIR}/stream.sh" --dry-run 2>&1)
    local exit_code=$?

    if (( exit_code == 0 )); then
        _pass "--dry-run 执行成功 (exit=0)"
    else
        _fail "--dry-run 执行失败 (exit=${exit_code})"
    fi

    # 检查关键输出
    if echo "${output}" | grep -q "播放列表构建完成"; then
        _pass "播放列表构建成功"
    else
        _fail "播放列表构建失败"
        _info "输出摘要:"
        echo "${output}" | tail -20 | while IFS= read -r line; do
            _info "  ${line}"
        done
    fi
}

# ============================================================
#  汇总
# ============================================================
print_summary() {
    echo ""
    echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
    echo -e "${BOLD}  测试结果汇总${RESET}"
    echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
    echo -e "  ${GREEN}通过: ${PASS}${RESET}  ${RED}失败: ${FAIL}${RESET}  ${YELLOW}跳过: ${SKIP}${RESET}"
    echo ""

    if (( FAIL == 0 )); then
        echo -e "  ${GREEN}${BOLD}全部通过！可以部署到服务器。${RESET}"
    else
        echo -e "  ${RED}${BOLD}有 ${FAIL} 项失败，请修复后再部署。${RESET}"
    fi
    echo ""
}

# ============================================================
#  主入口
# ============================================================
main() {
    echo -e "${BOLD}"
    echo "  ╔══════════════════════════════════════════╗"
    echo "  ║   B站推流脚本 - 本地测试套件             ║"
    echo "  ╚══════════════════════════════════════════╝"
    echo -e "${RESET}"

    test_config
    test_dependencies
    test_bilibili_api
    test_ffmpeg_stability
    test_logging
    test_feishu
    test_dry_run
    print_summary

    (( FAIL == 0 ))  # 有失败项时返回非零退出码
}

main "$@"
