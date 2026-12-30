# Xray REALITY Vision

Xray VLESS + TCP + REALITY + Vision 一键安装脚本（Linux，需 `root` 运行，安装目录 `/root/xray`）。

## 安装

默认安装（端口 `443`、UUID 自动生成、SNI `itunes.apple.com`、指纹 `chrome`）：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh)
```

自定义参数安装：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh) -p 8443 -s www.apple.com -f safari
```

## 参数

| 参数 | 短参数 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `--port <PORT>` | `-p` | `443` | 监听端口（1-65535） |
| `--uuid <UUID>` | `-u` | 自动生成 | 节点 UUID |
| `--sni <DOMAIN>` | `-s` | `itunes.apple.com` | REALITY SNI |
| `--dest <HOST:PORT>` | `-d` | `<SNI>:443` | 回落目标地址 |
| `--fp <FP>` | `-f` | `chrome` | uTLS 指纹 |
| `--short-id <HEX>` | — | 自动生成 | 1-16 位偶数长度十六进制 |
| `--ip <IP>` | — | 自动探测 | 分享链接服务器地址 |
| `--tag <NAME>` | — | `xray-reality` | 分享链接备注 |
| `--allow-bt` | — | 关闭 | 允许 BitTorrent 流量 |
| `--bbr` | — | 关闭 | 开启 BBR |
| `--info` | — | — | 查看节点信息与分享链接 |
| `--uninstall` | — | — | 卸载 Xray |
| `--help` | `-h` | — | 显示帮助 |

## 常用操作

```bash
# 查看节点信息与分享链接
bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh) --info

# 卸载
bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh) --uninstall
```
