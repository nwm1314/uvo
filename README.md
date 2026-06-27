# UVO - Universal VPS Orchestrator

一键服务器初始化、安全加固、容器部署、Cloudflare DNS 联动。

## 快速开始

```bash
curl -fsSL https://raw.githubusercontent.com/nwm1314/uvo/main/install.sh | sudo bash -s -- --skip-cf
```

## 支持系统

- Ubuntu 22.04 / 24.04
- Debian 11 / 12
- CentOS Stream 8+
- Rocky Linux 8+
- AlmaLinux 8+

## 功能模块

| 模块 | 功能 |
|------|------|
| 系统适配 | 自动识别发行版，统一包管理接口 |
| SSH 加固 | 随机端口、禁用密码登录、强加密算法 |
| 防火墙 | ufw / firewalld 自动配置 |
| 内核调优 | BBR 启用、TCP 窗口优化、文件句柄调优 |
| Docker | Engine + Compose V2 安装 |
| Nginx | 反向代理模板（WebSocket、安全 Header） |
| Cloudflare | 自动创建/更新 DNS A 记录 |

## 使用方式

```bash
# 交互式运行
sudo ./uvo.sh

# 全静默模式
sudo ./uvo.sh \
  --ssh-port 23456 \
  --cf-token YOUR_TOKEN \
  --cf-zone-id YOUR_ZONE_ID \
  --cf-domain api.example.com \
  --mirror-cn

# 跳过特定模块
sudo ./uvo.sh --skip-cf --skip-docker --mirror-cn
```

## 参数说明

| 参数 | 说明 |
|------|------|
| `--ssh-port PORT` | 自定义 SSH 端口 (1024-65535) |
| `--cf-token TOKEN` | Cloudflare API Token |
| `--cf-zone-id ID` | Cloudflare Zone ID |
| `--cf-domain DOMAIN` | 域名 (如 api.example.com) |
| `--skip-cf` | 跳过 Cloudflare 配置 |
| `--skip-hardening` | 跳过安全加固 |
| `--skip-docker` | 跳过 Docker 安装 |
| `--skip-nginx` | 跳过 Nginx 安装 |
| `--mirror-cn` | 使用中国大陆镜像源 |

## License

MIT
