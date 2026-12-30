#!/usr/bin/env bash
set -euo pipefail

INSTALL_DIR="/root/xray"
XRAY_BIN="${INSTALL_DIR}/xray"
CONFIG_FILE="${INSTALL_DIR}/config.json"
INFO_FILE="${INSTALL_DIR}/info.txt"
SERVICE_FILE="/etc/systemd/system/xray.service"
BBR_SYSCTL_FILE="/etc/sysctl.d/99-xray-bbr.conf"

reset_defaults() {
  PORT="443"
  UUID=""
  SNI="itunes.apple.com"
  DEST=""
  FP="chrome"
  SHORT_ID=""
  SERVER_IP=""
  TAG="xray-reality"
  ALLOW_BT=0
  ENABLE_BBR=0
  ACTION="install"
  PRIVATE_KEY=""
  PUBLIC_KEY=""
}

reset_defaults

log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
die() { log_error "$*"; exit 1; }

usage() {
  cat <<'EOF'
用法: curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh | bash -s -- [选项]

默认配置:
  安装目录: /root/xray (必须使用 root 运行)
  协议组合: VLESS + TCP + REALITY + xtls-rprx-vision
  端口:     443
  UUID:     自动生成
  SNI:      itunes.apple.com
  Dest:     <SNI>:443
  FP:       chrome
  ShortId:  自动生成 16 位十六进制

选项:
  -p, --port <PORT>       监听端口，范围 1-65535 (默认: 443)
  -u, --uuid <UUID>       自定义 UUID (默认: 自动生成)
  -s, --sni <DOMAIN>      REALITY serverNames (默认: itunes.apple.com)
  -d, --dest <HOST:PORT>  REALITY 回落目标 (默认: <SNI>:443)
  -f, --fp <FP>           客户端 uTLS 指纹 (默认: chrome)
                          可选: chrome, firefox, safari, ios, android, edge, 360, qq, random, randomized
      --short-id <HEX>    自定义 ShortId，1-16 位偶数长度十六进制 (默认: 自动生成)
      --ip <IP>           指定分享链接中的服务器 IP/域名 (默认: 自动探测)
      --tag <NAME>        分享链接备注名称 (默认: xray-reality)
      --allow-bt          允许 BitTorrent 流量 (默认: 阻断 BT)
      --bbr               开启 Linux 内核 BBR 加速 (默认: 不修改系统内核参数)
      --info              查看已安装的节点信息与 vless:// 链接
      --uninstall         卸载 Xray 并清理 /root/xray 与 systemd 服务
  -h, --help              显示此帮助信息
EOF
}

validate_port() {
  [[ "$1" =~ ^[0-9]+$ ]] || return 1
  local num=$((10#$1))
  (( num >= 1 && num <= 65535 ))
}

validate_uuid() {
  [[ "$1" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]
}

validate_sni() {
  local sni="$1"
  [[ -n "$sni" && ${#sni} -le 253 ]] || return 1
  [[ "$sni" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$ ]]
}

validate_dest() {
  local dest="$1" host="" port=""
  if [[ "$dest" =~ ^\[([0-9a-fA-F:]+)\]:([0-9]+)$ ]]; then
    host="${BASH_REMATCH[1]}"
    port="${BASH_REMATCH[2]}"
    [[ -n "$host" ]] || return 1
  elif [[ "$dest" =~ ^([^:[:space:]]+):([0-9]+)$ ]]; then
    host="${BASH_REMATCH[1]}"
    port="${BASH_REMATCH[2]}"
    validate_sni "$host" || return 1
  else
    return 1
  fi
  validate_port "$port"
}

validate_fp() {
  case "$1" in
    chrome|firefox|safari|ios|android|edge|360|qq|random|randomized) return 0 ;;
    *) return 1 ;;
  esac
}

validate_short_id() {
  [[ "$1" =~ ^[0-9a-fA-F]{1,16}$ ]] && (( ${#1} % 2 == 0 ))
}

validate_ip() {
  local ip="$1"
  [[ -n "$ip" ]] || return 1
  case "$ip" in
    *[[:space:]\"\'\\/?#@]*) return 1 ;;
  esac
  if [[ "$ip" == *:* ]]; then
    [[ "$ip" =~ ^[0-9a-fA-F:]+$ ]]
  else
    validate_sni "$ip"
  fi
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '%s' "$s"
}

urlencode() {
  local LC_ALL=C str="$1" i ch code hex out=""
  for (( i = 0; i < ${#str}; i++ )); do
    ch="${str:i:1}"
    case "$ch" in
      [a-zA-Z0-9.~_-]) out+="$ch" ;;
      *)
        printf -v code '%d' "'$ch"
        printf -v hex '%%%02X' "$(( code & 255 ))"
        out+="$hex"
        ;;
    esac
  done
  printf '%s' "$out"
}

format_host_for_uri() {
  local host="$1"
  if [[ "$host" == *:* && "$host" != \[*\] ]]; then
    printf '[%s]' "$host"
  else
    printf '%s' "$host"
  fi
}

build_vless_uri() {
  local uuid="$1" ip="$2" port="$3" sni="$4" fp="$5" pbk="$6" sid="$7" tag="$8"
  printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=%s&pbk=%s&sid=%s&type=tcp#%s\n' \
    "$uuid" "$(format_host_for_uri "$ip")" "$port" "$sni" "$fp" "$pbk" "$sid" "$(urlencode "$tag")"
}

detect_arch() {
  case "${1:-$(uname -m)}" in
    x86_64|amd64) printf '64\n' ;;
    aarch64|arm64) printf 'arm64-v8a\n' ;;
    armv7l|armv7) printf 'arm32-v7a\n' ;;
    riscv64) printf 'riscv64\n' ;;
    *) return 1 ;;
  esac
}

parse_x25519_output() {
  local line key val
  PRIVATE_KEY=""
  PUBLIC_KEY=""
  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ "$line" == *:* ]] || continue
    key="${line%%:*}"
    val="$(printf '%s' "${line#*:}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    case "$key" in
      "Private key"|"PrivateKey") PRIVATE_KEY="$val" ;;
      "Public key"|"PublicKey"|"Password"|"Password (PublicKey)") PUBLIC_KEY="$val" ;;
    esac
  done <<< "$1"
  [[ -n "$PRIVATE_KEY" && -n "$PUBLIC_KEY" ]]
}

render_config_json() {
  local port="$1" uuid="$2" dest="$3" sni="$4" private_key="$5" short_id="$6" allow_bt="$7"
  local bt_rule=""
  if [[ "$allow_bt" -eq 0 ]]; then
    bt_rule=',
      {
        "type": "field",
        "protocol": [
          "bittorrent"
        ],
        "outboundTag": "block"
      }'
  fi
  cat <<EOF
{
  "log": {
    "loglevel": "warning",
    "access": "none"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${port},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "$(json_escape "$uuid")",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "$(json_escape "$dest")",
          "xver": 0,
          "serverNames": [
            "$(json_escape "$sni")"
          ],
          "privateKey": "$(json_escape "$private_key")",
          "shortIds": [
            "$(json_escape "$short_id")"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ],
        "routeOnly": true
      }
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom"
    },
    {
      "tag": "block",
      "protocol": "blackhole"
    }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      {
        "type": "field",
        "ip": [
          "geoip:private"
        ],
        "outboundTag": "block"
      }${bt_rule}
    ]
  }
}
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p|--port) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; PORT="$2"; shift 2 ;;
      -u|--uuid) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; UUID="$2"; shift 2 ;;
      -s|--sni) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; SNI="$2"; shift 2 ;;
      -d|--dest) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; DEST="$2"; shift 2 ;;
      -f|--fp) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; FP="$2"; shift 2 ;;
      --short-id) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; SHORT_ID="$2"; shift 2 ;;
      --ip) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; SERVER_IP="$2"; shift 2 ;;
      --tag) [[ $# -ge 2 ]] || { log_error "参数 $1 缺少值"; return 1; }; TAG="$2"; shift 2 ;;
      --allow-bt) ALLOW_BT=1; shift ;;
      --bbr) ENABLE_BBR=1; shift ;;
      --info) ACTION="info"; shift ;;
      --uninstall) ACTION="uninstall"; shift ;;
      -h|--help) ACTION="help"; shift ;;
      *) log_error "未知参数: $1 (使用 --help 查看帮助)"; return 1 ;;
    esac
  done

  [[ "$ACTION" == "install" ]] || return 0
  [[ -n "$DEST" ]] || DEST="${SNI}:443"

  validate_port "$PORT" || { log_error "无效端口: ${PORT} (须为 1-65535 的整数)"; return 1; }
  PORT="$((10#$PORT))"
  [[ -z "$UUID" ]] || validate_uuid "$UUID" || { log_error "无效 UUID: ${UUID}"; return 1; }
  validate_sni "$SNI" || { log_error "无效 SNI 域名: ${SNI}"; return 1; }
  validate_dest "$DEST" || { log_error "无效 dest 地址: ${DEST} (格式须为 host:port)"; return 1; }
  validate_fp "$FP" || { log_error "无效 uTLS 指纹: ${FP}"; return 1; }
  [[ -z "$SHORT_ID" ]] || validate_short_id "$SHORT_ID" || { log_error "无效 short-id: ${SHORT_ID} (须为 1-16 位偶数长度十六进制)"; return 1; }
  [[ -z "$SERVER_IP" ]] || validate_ip "$SERVER_IP" || { log_error "无效服务器地址: ${SERVER_IP}"; return 1; }
}

check_root() {
  [[ "${EUID:-$(id -u)}" -eq 0 ]] || die "请使用 root 用户运行此脚本（例如先执行 sudo -i 后再执行）"
}

check_os_and_systemd() {
  [[ "$(uname -s)" == "Linux" ]] || die "此安装脚本仅支持 Linux 系统"
  command -v systemctl >/dev/null 2>&1 || die "未检测到 systemd (systemctl)，无法托管 Xray 服务"
}

install_dependencies() {
  local missing=() pkg_cmd="" pkgs=() p
  command -v curl >/dev/null 2>&1 || missing+=("curl")
  command -v unzip >/dev/null 2>&1 || missing+=("unzip")
  command -v openssl >/dev/null 2>&1 || missing+=("openssl")
  command -v ss >/dev/null 2>&1 || missing+=("iproute2")
  [[ ${#missing[@]} -gt 0 ]] || return 0

  log_info "安装必要依赖: ${missing[*]}"
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"
  elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then
    command -v dnf >/dev/null 2>&1 && pkg_cmd="dnf" || pkg_cmd="yum"
    for p in "${missing[@]}"; do
      [[ "$p" == "iproute2" ]] && pkgs+=("iproute") || pkgs+=("$p")
    done
    "$pkg_cmd" install -y "${pkgs[@]}"
  elif command -v pacman >/dev/null 2>&1; then
    pacman -Sy --noconfirm "${missing[@]}"
  elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install "${missing[@]}"
  else
    die "无法识别包管理器，请手动安装: ${missing[*]}"
  fi
}

check_port_available() {
  local lines
  lines="$(ss -tlnp 2>/dev/null | awk -v p=":${PORT}" '$4 ~ (p "$")' || true)"
  [[ -n "$lines" ]] || return 0
  if printf '%s\n' "$lines" | grep -vq '"xray"'; then
    log_error "端口 ${PORT} 已被其他进程占用:"
    printf '%s\n' "$lines" >&2
    exit 1
  fi
}

download_and_install_xray() {
  local arch_zip base_url zip_name dgst_name tmp_dir expected_sha actual_sha
  arch_zip="$(detect_arch)" || die "不支持的 CPU 架构: $(uname -m)"
  base_url="https://github.com/XTLS/Xray-core/releases/latest/download"
  zip_name="Xray-linux-${arch_zip}.zip"
  dgst_name="${zip_name}.dgst"
  tmp_dir="$(mktemp -d)"
  trap "rm -rf '$tmp_dir'" EXIT

  log_info "下载 Xray-core (${zip_name})..."
  curl -fL --retry 3 --connect-timeout 15 -o "${tmp_dir}/${zip_name}" "${base_url}/${zip_name}"
  curl -fL --retry 3 --connect-timeout 15 -o "${tmp_dir}/${dgst_name}" "${base_url}/${dgst_name}"

  log_info "校验 SHA256 完整性..."
  expected_sha="$(awk -F'= *' '/^SHA2-256=/ {print $2; exit}' "${tmp_dir}/${dgst_name}" | tr -d '[:space:]')"
  [[ -n "$expected_sha" ]] || die "无法从 ${dgst_name} 解析 SHA2-256 校验值"

  if command -v sha256sum >/dev/null 2>&1; then
    actual_sha="$(sha256sum "${tmp_dir}/${zip_name}" | awk '{print $1}')"
  elif command -v openssl >/dev/null 2>&1; then
    actual_sha="$(openssl dgst -sha256 "${tmp_dir}/${zip_name}" | awk '{print $NF}')"
  else
    die "缺少 sha256sum 或 openssl，无法校验安装包"
  fi
  [[ "$expected_sha" == "$actual_sha" ]] || die "SHA256 校验失败 (期望: ${expected_sha}, 实际: ${actual_sha})"

  unzip -q -o "${tmp_dir}/${zip_name}" xray geoip.dat geosite.dat -d "${tmp_dir}/extract"

  if systemctl is-active --quiet xray 2>/dev/null; then
    log_info "停止正在运行的 xray 服务..."
    systemctl stop xray
  fi

  mkdir -p "$INSTALL_DIR"
  chmod 700 "$INSTALL_DIR"
  install -m 755 "${tmp_dir}/extract/xray" "$XRAY_BIN"
  install -m 644 "${tmp_dir}/extract/geoip.dat" "${INSTALL_DIR}/geoip.dat"
  install -m 644 "${tmp_dir}/extract/geosite.dat" "${INSTALL_DIR}/geosite.dat"

  rm -rf "$tmp_dir"
  trap - EXIT
  log_info "Xray-core 已安装至 ${INSTALL_DIR} ($("$XRAY_BIN" version | head -n 1))"
}

write_config_and_verify() {
  local tmp_cfg
  tmp_cfg="$(mktemp "${INSTALL_DIR}/.config.XXXXXX.json")"
  render_config_json "$PORT" "$UUID" "$DEST" "$SNI" "$PRIVATE_KEY" "$SHORT_ID" "$ALLOW_BT" > "$tmp_cfg"
  chmod 600 "$tmp_cfg"
  log_info "校验 Xray 配置..."
  if ! XRAY_LOCATION_ASSET="$INSTALL_DIR" "$XRAY_BIN" run -test -config "$tmp_cfg"; then
    rm -f "$tmp_cfg"
    die "Xray 配置校验失败"
  fi
  mv -f "$tmp_cfg" "$CONFIG_FILE"
  chmod 600 "$CONFIG_FILE"
}

write_systemd_service() {
  log_info "写入 systemd 服务: ${SERVICE_FILE}"
  cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Xray Service (VLESS TCP REALITY Vision)
Documentation=https://github.com/XTLS/Xray-core
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
Environment="XRAY_LOCATION_ASSET=${INSTALL_DIR}"
ExecStart=${XRAY_BIN} run -config ${CONFIG_FILE}
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576
NoNewPrivileges=true
CapabilityBoundingSet=CAP_NET_BIND_SERVICE CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_BIND_SERVICE CAP_NET_ADMIN

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now xray
  sleep 1
  if ! systemctl is-active --quiet xray; then
    log_error "Xray 启动失败，最近日志如下:"
    journalctl -u xray -n 20 --no-pager >&2 || true
    exit 1
  fi
}

configure_firewall() {
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "^Status: active"; then
    log_info "检测到 ufw 已启用，放行端口 ${PORT}/tcp"
    ufw allow "${PORT}/tcp" >/dev/null
  elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    log_info "检测到 firewalld 已启用，放行端口 ${PORT}/tcp"
    firewall-cmd --permanent --add-port="${PORT}/tcp" >/dev/null
    firewall-cmd --reload >/dev/null
  fi
}

configure_bbr() {
  [[ "$ENABLE_BBR" -eq 1 ]] || return 0
  log_info "开启内核 BBR 拥塞控制..."
  printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' > "$BBR_SYSCTL_FILE"
  sysctl --system >/dev/null 2>&1 || sysctl -p "$BBR_SYSCTL_FILE" >/dev/null 2>&1 || log_warn "应用 BBR sysctl 参数失败，请检查内核版本"
}

detect_public_ip() {
  local ip=""
  ip="$(curl -4fsSL --connect-timeout 5 https://api.ipify.org 2>/dev/null || true)"
  [[ -n "$ip" ]] || ip="$(curl -4fsSL --connect-timeout 5 https://ifconfig.me/ip 2>/dev/null || true)"
  [[ -n "$ip" ]] || ip="$(curl -6fsSL --connect-timeout 5 https://api64.ipify.org 2>/dev/null || true)"
  printf '%s' "$ip" | tr -d '[:space:]'
}

save_and_print_info() {
  cat > "$INFO_FILE" <<EOF
================ Xray REALITY 节点信息 ================
安装目录: ${INSTALL_DIR}
配置文件: ${CONFIG_FILE}
协议:     VLESS + TCP + REALITY + Vision
地址:     ${SERVER_IP}
端口:     ${PORT}
UUID:     ${UUID}
Flow:     xtls-rprx-vision
SNI:      ${SNI}
Dest:     ${DEST}
FP:       ${FP}
ShortId:  ${SHORT_ID}
PublicKey: ${PUBLIC_KEY}
阻断 BT:  $([[ "$ALLOW_BT" -eq 0 ]] && echo "是" || echo "否")

分享链接 (vless://):
$1
=======================================================
EOF
  chmod 600 "$INFO_FILE"
  printf '\n'
  cat "$INFO_FILE"
  printf '\n'
  log_info "节点信息已保存至 ${INFO_FILE} (权限 600)"
}

show_info() {
  check_root
  [[ -f "$INFO_FILE" ]] || die "未找到节点信息文件: ${INFO_FILE} (请先运行安装)"
  cat "$INFO_FILE"
}

uninstall_xray() {
  check_root
  log_info "正在卸载 Xray..."
  if command -v systemctl >/dev/null 2>&1; then
    systemctl is-active --quiet xray 2>/dev/null && systemctl stop xray || true
    systemctl is-enabled --quiet xray 2>/dev/null && systemctl disable xray || true
  fi
  if [[ -f "$SERVICE_FILE" ]]; then
    rm -f "$SERVICE_FILE"
    command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload || true
  fi
  if [[ -f "$BBR_SYSCTL_FILE" ]]; then
    rm -f "$BBR_SYSCTL_FILE"
    command -v sysctl >/dev/null 2>&1 && sysctl --system >/dev/null 2>&1 || true
  fi
  [[ -d "$INSTALL_DIR" ]] && rm -rf "$INSTALL_DIR"
  log_info "卸载完成，已清理 ${INSTALL_DIR} 与 ${SERVICE_FILE}"
}

main() {
  parse_args "$@" || exit 1
  case "$ACTION" in
    help) usage; exit 0 ;;
    info) show_info; exit 0 ;;
    uninstall) uninstall_xray; exit 0 ;;
  esac

  check_root
  check_os_and_systemd
  install_dependencies
  check_port_available
  download_and_install_xray

  [[ -n "$UUID" ]] || UUID="$("$XRAY_BIN" uuid)"
  [[ -n "$SHORT_ID" ]] || SHORT_ID="$(openssl rand -hex 8)"

  local x25519_out
  x25519_out="$("$XRAY_BIN" x25519)"
  parse_x25519_output "$x25519_out" || die "无法解析 xray x25519 输出: ${x25519_out}"

  if [[ -z "$SERVER_IP" ]]; then
    SERVER_IP="$(detect_public_ip)"
    [[ -n "$SERVER_IP" ]] || die "自动探测公网 IP 失败，请使用 --ip <IP> 手动指定"
  fi

  write_config_and_verify
  write_systemd_service
  configure_firewall
  configure_bbr
  save_and_print_info "$(build_vless_uri "$UUID" "$SERVER_IP" "$PORT" "$SNI" "$FP" "$PUBLIC_KEY" "$SHORT_ID" "$TAG")"
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
