#!/usr/bin/env bash
# ============================================================
#  B站推流脚本 - 配置文件（最终版）
#  部署时仅需修改此文件
# ============================================================

# ========== B站账号配置 ==========
# 直播间 ID（在直播中心查看）
ROOM_ID="23567432"

# CSRF Token（从浏览器 Cookie 中的 bili_jct 字段获取）
CSRF_TOKEN="4635a8e0dde1f9e5009bb518c5b8e9cd"

# 直播分区 ID（默认 371 = 虚拟主播，其他分区请查询 B 站 API）
AREA_V2=371

# 直播间标题
LIVE_TITLE="24小时直播"

# 额外的 Cookie 字段（可选，某些操作可能需要 SESSDATA 等）
# 格式: "SESSDATA=xxx; DedeUserID=xxx; bili_jct=xxx"
BILIBILI_COOKIES=""

# ========== 推流配置 ==========
# 是否通过 API 自动开播获取推流码（true = 自动, false = 手动填写下方地址）
AUTO_START_LIVE="true"

# 手动模式：直接填入推流地址和密钥（AUTO_START_LIVE=false 时使用）
RTMP_URL=""
STREAM_KEY=""

# ========== 视频源配置 ==========
# 视频文件所在目录（绝对路径）
VIDEO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/data/videos"

# 匹配的视频后缀（用 | 分隔）
VIDEO_EXTENSIONS="mp4|flv|mkv|avi|ts"

# 是否随机播放（true / false）
SHUFFLE="false"

# ========== ffmpeg 推流参数 ==========
# 编码模式: "copy" = 不转码直推（推荐）, "transcode" = 转码
ENCODE_MODE="copy"

# 转码参数（仅 ENCODE_MODE=transcode 时生效）
VIDEO_CODEC="libx264"
VIDEO_PRESET="veryfast"
VIDEO_BITRATE="2500k"
VIDEO_MAXRATE="2500k"
VIDEO_BUFSIZE="5000k"
AUDIO_CODEC="aac"
AUDIO_BITRATE="128k"
AUDIO_SAMPLERATE="44100"

# ffmpeg 重连参数
RECONNECT_ON_NETWORK_ERROR="1"       # 启用网络错误重连
RECONNECT_STREAMED="1"               # 流式传输时也重连
RECONNECT_DELAY_MAX="30"             # 最大重连延迟（秒）
RW_TIMEOUT="15000000"                # I/O 超时（微秒，15秒）

# ========== 日志配置 ==========
LOG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/logs"
LOG_RETAIN_DAYS=7

# ========== 飞书告警配置 ==========
FEISHU_WEBHOOK_URL=""
FEISHU_ALERT_INTERVAL=300

# ========== 重连配置 ==========
# 脚本级重连（ffmpeg 进程退出后的重启策略）
SCRIPT_RECONNECT_DELAY=10            # 重启前等待秒数
MAX_SCRIPT_RECONNECT_RETRIES=50      # 最大连续重启次数
MAX_BACKOFF=300                      # 指数退避最大等待秒数

# ========== 开播重试配置 ==========
# API 开播失败时的重试策略
START_LIVE_RETRY_DELAY=30            # 开播失败重试间隔（秒）
START_LIVE_MAX_RETRIES=10            # 开播最大重试次数
