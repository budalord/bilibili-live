#!/usr/bin/env python3
"""
B站直播推流脚本
功能：获取B站直播推流码并使用FFmpeg循环播放本地视频
"""

import requests
import json
import time
import subprocess
import argparse
import sys
import os
import signal
from pathlib import Path

class BilibiliLiveStreamer:
    def __init__(self):
        self.room_id = None
        self.csrf_token = None
        self.csrf = None
        self.cookies = None
        self.rtmp_url = None
        self.stream_key = None
        self.ffmpeg_process = None
        
    def set_credentials(self, room_id, csrf_token, csrf):
        """设置认证信息"""
        self.room_id = room_id
        self.csrf_token = csrf_token
        self.csrf = csrf
        
        # 构建cookies字符串
        self.cookies = {
            'bili_jct': csrf_token,
            # 这里可以添加其他必要的cookie字段
        }
        
    def get_live_info(self):
        """获取直播间信息"""
        url = f"https://api.live.bilibili.com/room/v1/Room/get_info"
        params = {'room_id': self.room_id}
        
        try:
            response = requests.get(url, params=params, cookies=self.cookies, timeout=10)
            response.raise_for_status()
            data = response.json()
            
            if data.get('code') == 0:
                return data.get('data', {})
            else:
                print(f"获取直播间信息失败: {data.get('message', '未知错误')}")
                return None
        except Exception as e:
            print(f"请求失败: {e}")
            return None
    
    def start_live(self, title="直播标题", area_v2=371):  # 371为虚拟主播分区
        """开始直播并获取推流码"""
        url = "https://api.live.bilibili.com/room/v1/Room/startLive"
        
        data = {
            'room_id': self.room_id,
            'platform': 'pc',
            'area_v2': area_v2,
            'csrf_token': self.csrf_token,
            'csrf': self.csrf,
        }
        
        headers = {
            'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
            'Referer': f'https://live.bilibili.com/{self.room_id}',
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36'
        }
        
        try:
            response = requests.post(url, data=data, headers=headers, cookies=self.cookies, timeout=10)
            response.raise_for_status()
            result = response.json()
            
            if result.get('code') == 0:
                rtmp_data = result.get('data', {}).get('rtmp', {})
                self.rtmp_url = rtmp_data.get('addr')
                self.stream_key = rtmp_data.get('code')
                
                if self.rtmp_url and self.stream_key:
                    print("开播成功！")
                    print(f"RTMP服务器: {self.rtmp_url}")
                    print(f"推流码: {self.stream_key}")
                    return True
                else:
                    print("获取推流信息失败")
                    return False
            else:
                print(f"开播失败: {result.get('message', '未知错误')}")
                return False
                
        except Exception as e:
            print(f"开播请求失败: {e}")
            return False
    
    def stop_live(self):
        """停止直播"""
        url = "https://api.live.bilibili.com/room/v1/Room/stopLive"
        
        data = {
            'room_id': self.room_id,
            'csrf_token': self.csrf_token,
            'csrf': self.csrf,
        }
        
        headers = {
            'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
            'Referer': f'https://live.bilibili.com/{self.room_id}',
        }
        
        try:
            response = requests.post(url, data=data, headers=headers, cookies=self.cookies, timeout=10)
            response.raise_for_status()
            result = response.json()
            
            if result.get('code') == 0:
                print("下播成功！")
                return True
            else:
                print(f"下播失败: {result.get('message', '未知错误')}")
                return False
                
        except Exception as e:
            print(f"下播请求失败: {e}")
            return False
    
    def start_ffmpeg_stream(self, video_file, loop=True):
        """使用FFmpeg推流视频文件"""
        if not self.rtmp_url or not self.stream_key:
            print("推流信息不完整，无法开始推流")
            return False
            
        if not os.path.exists(video_file):
            print(f"视频文件不存在: {video_file}")
            return False
            
        rtmp_push_url = f"{self.rtmp_url}/{self.stream_key}"
        
        # FFmpeg命令参数
        ffmpeg_cmd = [
            'ffmpeg',
            '-re',  # 按原速度读取
            '-stream_loop', '-1' if loop else '0',  # 循环播放
            '-i', video_file,  # 输入文件
            '-c:v', 'libx264',  # 视频编码器
            '-preset', 'fast',  # 编码预设
            '-maxrate', '2500k',  # 最大码率
            '-bufsize', '5000k',  # 缓冲区大小
            '-g', '50',  # GOP大小
            '-c:a', 'aac',  # 音频编码器
            '-b:a', '128k',  # 音频码率
            '-ar', '44100',  # 音频采样率
            '-f', 'flv',  # 输出格式
            rtmp_push_url  # 推流地址
        ]
        
        try:
            print("开始推流...")
            print(f"推流地址: {rtmp_push_url}")
            print(f"视频文件: {video_file}")
            print("按 Ctrl+C 停止推流")
            
            # 启动FFmpeg进程
            self.ffmpeg_process = subprocess.Popen(
                ffmpeg_cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                universal_newlines=True
            )
            
            # 等待进程结束
            self.ffmpeg_process.wait()
            
        except KeyboardInterrupt:
            print("\n正在停止推流...")
            self.stop_ffmpeg_stream()
        except Exception as e:
            print(f"FFmpeg推流失败: {e}")
            return False
            
        return True
    
    def stop_ffmpeg_stream(self):
        """停止FFmpeg推流"""
        if self.ffmpeg_process:
            try:
                self.ffmpeg_process.terminate()
                self.ffmpeg_process.wait(timeout=5)
                print("推流已停止")
            except subprocess.TimeoutExpired:
                self.ffmpeg_process.kill()
                print("强制停止推流")
            except Exception as e:
                print(f"停止推流时出错: {e}")

def signal_handler(sig, frame):
    """信号处理函数"""
    print('\n正在退出...')
    if streamer.ffmpeg_process:
        streamer.stop_ffmpeg_stream()
    streamer.stop_live()
    sys.exit(0)

def main():
    parser = argparse.ArgumentParser(description='B站直播推流工具')
    
    subparsers = parser.add_subparsers(dest='command', help='可用命令')
    
    # 开始直播命令
    start_parser = subparsers.add_parser('start', help='开始直播')
    start_parser.add_argument('--room_id', required=True, help='直播间ID')
    start_parser.add_argument('--csrf_token', required=True, help='CSRF Token')
    start_parser.add_argument('--csrf', required=True, help='CSRF')
    start_parser.add_argument('--video', required=True, help='视频文件路径')
    start_parser.add_argument('--title', default='直播标题', help='直播标题')
    start_parser.add_argument('--area', type=int, default=371, help='直播分区')
    start_parser.add_argument('--no-loop', action='store_true', help='不循环播放')
    
    # 停止直播命令
    stop_parser = subparsers.add_parser('stop', help='停止直播')
    stop_parser.add_argument('--room_id', required=True, help='直播间ID')
    stop_parser.add_argument('--csrf_token', required=True, help='CSRF Token')
    stop_parser.add_argument('--csrf', required=True, help='CSRF')
    
    args = parser.parse_args()
    
    if not args.command:
        parser.print_help()
        return
        
    global streamer
    streamer = BilibiliLiveStreamer()
    
    # 注册信号处理
    signal.signal(signal.SIGINT, signal_handler)
    signal.signal(signal.SIGTERM, signal_handler)
    
    # 设置认证信息
    streamer.set_credentials(args.room_id, args.csrf_token, args.csrf)
    
    if args.command == 'start':
        # 开始直播
        if streamer.start_live(args.title, args.area):
            # 开始推流
            loop = not args.no_loop
            streamer.start_ffmpeg_stream(args.video, loop)
        
        # 清理资源
        streamer.stop_live()
        
    elif args.command == 'stop':
        # 停止直播
        streamer.stop_live()

if __name__ == '__main__':
    main()