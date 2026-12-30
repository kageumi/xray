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
| `--fp <FP>` | `-f` | `chrome` | uTLS 指纹 |
| `--info` | — | — | 查看节点配置 |
| `--upgrade` | — | — | 升级 xray（保留现有配置） |
| `--uninstall` | — | — | 卸载 |
| `--help` | `-h` | — | 显示帮助 |

## 常用操作

```bash
# 查看节点配置（v2ray / mihomo / sing-box）
bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh) --info

# 升级
bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh) --upgrade

# 卸载
bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh) --uninstall
```
