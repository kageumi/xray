# Xray VLESS + TCP + REALITY + Vision 一键安装脚本

单文件、最小权限、默认安全的 Linux 一键安装脚本。所有 Xray 文件统一安装在 `/root/xray`，必须使用 `root` 用户运行。

## 默认配置

| 项目 | 默认值 |
| :--- | :--- |
| 安装目录 | `/root/xray` (权限 `700`) |
| 协议组合 | VLESS + TCP + REALITY + `xtls-rprx-vision` |
| 端口 (`--port`) | `443` |
| UUID (`--uuid`) | 自动生成 (`xray uuid`) |
| SNI (`--sni`) | `itunes.apple.com` |
| Dest (`--dest`) | `<SNI>:443` |
| FP (`--fp`) | `chrome` |
| ShortId (`--short-id`) | 自动生成 16 位十六进制（不启用空 `shortId`） |
| 路由安全 | 默认阻断 `geoip:private` 与 `bittorrent` |
| 访问日志 | 关闭 (`access: "none"`) |
| BBR | 默认不修改系统内核参数（可选 `--bbr` 开启） |

## 快速使用

### 1. 默认安装

```bash
curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh | bash
```

### 2. 自定义参数安装

```bash
# 修改端口、SNI、指纹
curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh | bash -s -- -p 8443 -s www.apple.com -f safari

# 完整自定义示例（含备注、允许 BT、开启 BBR）
curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh | bash -s -- \
  --port 443 \
  --uuid 11111111-2222-3333-4444-555555555555 \
  --sni itunes.apple.com \
  --dest itunes.apple.com:443 \
  --fp chrome \
  --short-id 0123456789abcdef \
  --tag my-node \
  --allow-bt \
  --bbr
```

## 全部参数

| 参数 | 短参数 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `--port <PORT>` | `-p` | `443` | 监听端口（1-65535） |
| `--uuid <UUID>` | `-u` | 自动生成 | 自定义 UUID |
| `--sni <DOMAIN>` | `-s` | `itunes.apple.com` | REALITY `serverNames` |
| `--dest <HOST:PORT>` | `-d` | `<SNI>:443` | REALITY 回落目标 |
| `--fp <FP>` | `-f` | `chrome` | 客户端 uTLS 指纹（`chrome`/`firefox`/`safari`/`ios`/`android`/`edge`/`360`/`qq`/`random`/`randomized`） |
| `--short-id <HEX>` | — | 自动生成 | 1-16 位偶数长度十六进制 |
| `--ip <IP>` | — | 自动探测 | 指定分享链接中的服务器 IP/域名 |
| `--tag <NAME>` | — | `xray-reality` | 分享链接备注名（自动 URL 编码） |
| `--allow-bt` | — | 关闭 | 允许 BitTorrent 流量 |
| `--bbr` | — | 关闭 | 开启 Linux 内核 BBR 拥塞控制 |
| `--info` | — | — | 查看已安装节点信息与 `vless://` 链接 |
| `--uninstall` | — | — | 卸载 Xray 并清理 `/root/xray` 与 systemd 服务 |
| `--help` | `-h` | — | 显示帮助信息 |

## 安装目录结构

```text
/root/xray/
├── xray         # Xray-core 二进制
├── geoip.dat    # 路由数据
├── geosite.dat  # 路由数据
├── config.json  # 服务端配置 (chmod 600)
└── info.txt     # 节点摘要与 vless:// 分享链接 (chmod 600)
```

系统仅写入一个 systemd 服务文件：`/etc/systemd/system/xray.service`（开启 `--bbr` 时另写入 `/etc/sysctl.d/99-xray-bbr.conf`）。

## 常用管理命令

```bash
# 查看节点信息与分享链接
curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh | bash -s -- --info

# 查看服务状态与日志
systemctl status xray
journalctl -u xray -f

# 重启服务
systemctl restart xray

# 完全卸载
curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh | bash -s -- --uninstall
```

## 离线单元测试

```bash
bash tests/test_install.sh
```
