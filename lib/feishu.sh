#!/usr/bin/env bash
# ============================================================
#  飞书 Webhook 告警模块
#  发送富文本卡片消息，内置限流防止消息轰炸
# ============================================================

# 上次告警时间戳缓存文件
_FEISHU_LAST_ALERT_FILE="/tmp/.bilibili_stream_last_feishu_alert"

# 检查是否在限流窗口内
# 返回 0 = 可以发送, 1 = 被限流
_feishu_rate_check() {
    local alert_key="$1"
    local interval="${FEISHU_ALERT_INTERVAL:-300}"
    local now
    now="$(date +%s)"

    # 读取上次同类告警的时间
    local last_time=0
    if [[ -f "${_FEISHU_LAST_ALERT_FILE}" ]]; then
        local cached
        cached="$(grep "^${alert_key}=" "${_FEISHU_LAST_ALERT_FILE}" 2>/dev/null | tail -1)"
        if [[ -n "${cached}" ]]; then
            last_time="${cached#*=}"
        fi
    fi

    local diff=$(( now - last_time ))
    if (( diff < interval )); then
        return 1  # 被限流
    fi

    # 更新时间戳
    if [[ -f "${_FEISHU_LAST_ALERT_FILE}" ]]; then
        # 移除旧记录
        sed -i "/^${alert_key}=/d" "${_FEISHU_LAST_ALERT_FILE}" 2>/dev/null
    fi
    echo "${alert_key}=${now}" >> "${_FEISHU_LAST_ALERT_FILE}"
    return 0  # 可以发送
}

# 发送飞书告警
# 用法: send_feishu_alert <级别> <标题> <内容>
# 级别: ERROR / WARN / INFO
send_feishu_alert() {
    local level="${1:-ERROR}"
    local title="${2:-推流告警}"
    local content="${3:-未知错误}"

    # 检查 Webhook 是否已配置
    if [[ -z "${FEISHU_WEBHOOK_URL}" || "${FEISHU_WEBHOOK_URL}" == *"your_hook_id"* ]]; then
        log_warn "飞书 Webhook 未配置，跳过告警发送"
        return 1
    fi

    # 限流检查（用标题作为 key）
    local alert_key
    alert_key="$(echo "${title}" | md5sum | cut -d' ' -f1)"
    if ! _feishu_rate_check "${alert_key}"; then
        log_info "飞书告警被限流，跳过: ${title}"
        return 0
    fi

    # 获取服务器信息
    local hostname
    hostname="$(hostname 2>/dev/null || echo 'unknown')"
    local ip
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || echo 'unknown')"
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"

    # 获取最近错误日志
    local recent_errors=""
    if type get_recent_errors &>/dev/null; then
        recent_errors="$(get_recent_errors 5)"
    fi

    # 根据级别设置颜色
    local color="red"
    case "${level}" in
        INFO) color="green" ;;
        WARN) color="orange" ;;
        ERROR) color="red" ;;
    esac

    # 构建飞书卡片消息 JSON
    local json_payload
    json_payload=$(cat <<EOF
{
    "msg_type": "interactive",
    "card": {
        "header": {
            "title": {
                "tag": "plain_text",
                "content": "🚨 ${title}"
            },
            "template": "${color}"
        },
        "elements": [
            {
                "tag": "div",
                "fields": [
                    {
                        "is_short": true,
                        "text": {
                            "tag": "lark_md",
                            "content": "**告警级别：**\n${level}"
                        }
                    },
                    {
                        "is_short": true,
                        "text": {
                            "tag": "lark_md",
                            "content": "**触发时间：**\n${timestamp}"
                        }
                    }
                ]
            },
            {
                "tag": "div",
                "fields": [
                    {
                        "is_short": true,
                        "text": {
                            "tag": "lark_md",
                            "content": "**主机名：**\n${hostname}"
                        }
                    },
                    {
                        "is_short": true,
                        "text": {
                            "tag": "lark_md",
                            "content": "**IP 地址：**\n${ip}"
                        }
                    }
                ]
            },
            {
                "tag": "div",
                "text": {
                    "tag": "lark_md",
                    "content": "**错误详情：**\n\`\`\`\n${content}\n\`\`\`"
                }
            },
            {
                "tag": "div",
                "text": {
                    "tag": "lark_md",
                    "content": "**最近错误日志：**\n\`\`\`\n${recent_errors:-无}\n\`\`\`"
                }
            }
        ]
    }
}
EOF
)

    # 发送请求
    local http_code
    http_code=$(curl -s -o /dev/null -w "%{http_code}" \
        -X POST \
        -H "Content-Type: application/json" \
        -d "${json_payload}" \
        "${FEISHU_WEBHOOK_URL}" 2>/dev/null)

    if [[ "${http_code}" == "200" ]]; then
        log_info "飞书告警发送成功: ${title}"
        return 0
    else
        log_warn "飞书告警发送失败 (HTTP ${http_code}): ${title}"
        return 1
    fi
}
