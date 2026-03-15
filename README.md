# B站 24 小时推流脚本

使用 ffmpeg 在云服务器上 7×24 循环推流本地视频至 B 站直播间。**自动开播、自动重连、自动告警。**

## ✨ 功能

| 功能 | 说明 |
|------|------|
| 🔄 视频轮播 | concat demuxer 无缝拼接，无切换间隙 |
| 🔌 断线重连 | ffmpeg 原生重连 + 脚本级指数退避 + systemd 托管 |
| 📡 自动开播 | 通过 B 站 API 自动开播并获取推流码 |
| 📝 日志记录 | 按天滚动，自动清理过期文件 |
| 🚨 飞书告警 | 错误推送至飞书 Webhook，内置限流 |
| 🔧 一键部署 | `install.sh` 自动安装 + 注册 systemd 服务 |

## 📋 环境要求

- Linux 服务器（CentOS / Ubuntu / Debian）
- Bash 4.0+、ffmpeg、curl

## 🚀 部署步骤

### 1. 上传至服务器

```bash
scp -r bilibili-stream/ root@your-server:/root/
```

### 2. 一键安装

```bash
cd /root/bilibili-stream
sudo bash install.sh
```

### 3. 配置

```bash
sudo vim /opt/bilibili-stream/config.sh
```

**必填项：**

```bash
# B 站直播间 ID
ROOM_ID="你的房间号"

# CSRF Token（浏览器 Cookie 中的 bili_jct）
CSRF_TOKEN="你的csrf_token"

# 视频文件目录
VIDEO_DIR="/data/videos"
```

**获取 CSRF Token 的方法：**
1. 登录 B 站 → F12 → Application → Cookies
2. 找到 `bili_jct` 字段，复制其值

**可选配置：**

```bash
# 飞书 Webhook（推荐）
FEISHU_WEBHOOK_URL="https://open.feishu.cn/open-apis/bot/v2/hook/your_id"

# 如需完整 Cookie（某些账号可能需要）
BILIBILI_COOKIES="SESSDATA=xxx; DedeUserID=xxx; bili_jct=xxx"
```

### 4. 准备视频

```bash
mkdir -p /data/videos
cp /path/to/*.mp4 /data/videos/
```

### 5. 测试

```bash
# 验证配置（不推流）
bash /opt/bilibili-stream/stream.sh --dry-run
```

### 6. 启动

```bash
# 启动服务
sudo systemctl start bilibili-stream

# 设置开机自启
sudo systemctl enable bilibili-stream

# 查看状态
sudo systemctl status bilibili-stream

# 查看实时日志
tail -f /opt/bilibili-stream/logs/stream_$(date +%Y-%m-%d).log
# 或
journalctl -u bilibili-stream -f
```

## 📁 项目结构

```
bilibili-stream/
├── config.sh               # 配置（B站账号、视频目录、推流参数）
├── stream.sh               # 主入口
├── install.sh              # 一键部署
├── bilibili-stream.service # systemd 服务文件
├── lib/
│   ├── logger.sh           # 日志
│   ├── feishu.sh           # 飞书告警
│   ├── bilibili_api.sh     # B站 API（开播/关播）
│   ├── playlist.sh         # 播放列表（concat 格式）
│   └── ffmpeg_push.sh      # 推流引擎
├── logs/                   # 日志目录（自动创建）
└── README.md
```

## 🔧 进阶

### 手动模式（不调用 API）

如果你已经手动开播并获取了推流码：

```bash
# config.sh
AUTO_START_LIVE="false"
RTMP_URL="rtmp://live-push.bilivideo.com/live-bvc/"
STREAM_KEY="?streamname=live_xxx&key=xxx"
```

```bash
bash stream.sh --manual
```

### 转码推流

```bash
# config.sh
ENCODE_MODE="transcode"
VIDEO_BITRATE="2500k"
VIDEO_PRESET="veryfast"
```

> ⚠️ 转码需要较强的 CPU（建议 4 核以上），否则可能导致断流

### 随机播放

```bash
# config.sh
SHUFFLE="true"
```

## ❓ 常见问题

### Q: 之前用 Python/ffmpeg 10 分钟就断

这通常由以下原因导致：
1. **用了 `libx264` 转码但 CPU 不够** → 改用 `ENCODE_MODE="copy"`
2. **缺少 `-reconnect` 参数** → 本脚本已内置
3. **stderr 用 PIPE 导致阻塞** → 本脚本直接写日志文件
4. **视频切换有间隙** → 本脚本用 concat demuxer 无缝拼接

### Q: 推流提示 Connection refused

1. 确认 B 站直播间已开启（本脚本会自动开播）
2. 确认服务器防火墙放行出方向 1935 端口
3. 检查 CSRF_TOKEN 是否过期

### Q: 飞书收不到告警

```bash
# 测试 Webhook
curl -X POST -H "Content-Type: application/json" \
  -d '{"msg_type":"text","content":{"text":"test"}}' \
  YOUR_WEBHOOK_URL
```

### Q: 如何更新脚本

```bash
# 重新上传文件后
cd /root/bilibili-stream
sudo bash install.sh   # 会保留已有的 config.sh
sudo systemctl restart bilibili-stream
```

### Q: 如何停止

```bash
sudo systemctl stop bilibili-stream
```

## 📜 许可证

MIT License
