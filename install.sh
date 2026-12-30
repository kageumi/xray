#!/usr/bin/env bash
set -euo pipefail

DIR="/root/xray"
BIN="${DIR}/xray"
CFG="${DIR}/config.json"
SVC="${DIR}/xray.service"
SVC_LINK="/etc/systemd/system/xray.service"
BBR_CONF="/etc/sysctl.d/99-xray-bbr.conf"
TMP="${DIR}/tmp"

PORT=443
UUID=""
SNI="itunes.apple.com"
FP="chrome"
ACTION="install"

die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
log() { printf '[INFO] %s\n' "$*"; }

usage() {
  cat <<'EOF'
用法: bash <(curl -fsSL https://raw.githubusercontent.com/kageumi/xray/main/install.sh) [选项]

选项:
  -p, --port <PORT>   监听端口 (默认: 443)
  -u, --uuid <UUID>   节点 UUID (默认: 自动生成)
  -s, --sni <DOMAIN>  REALITY SNI (默认: itunes.apple.com)
  -f, --fp <FP>       uTLS 指纹 (默认: chrome)
      --info          查看节点配置
      --upgrade       升级 xray (保留现有配置，校验通过后替换)
      --uninstall     卸载
  -h, --help          显示帮助
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -p|--port) [[ $# -ge 2 ]] || die "参数 $1 缺少值"; PORT="$2"; shift 2 ;;
    -u|--uuid) [[ $# -ge 2 ]] || die "参数 $1 缺少值"; UUID="$2"; shift 2 ;;
    -s|--sni) [[ $# -ge 2 ]] || die "参数 $1 缺少值"; SNI="$2"; shift 2 ;;
    -f|--fp) [[ $# -ge 2 ]] || die "参数 $1 缺少值"; FP="$2"; shift 2 ;;
    --info) ACTION="info"; shift ;;
    --upgrade) ACTION="upgrade"; shift ;;
    --uninstall) ACTION="uninstall"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数: $1" ;;
  esac
done

if [[ "$ACTION" == "install" || "$ACTION" == "info" ]]; then
  case "$FP" in
    chrome|firefox|safari|ios|android|edge|360|qq|random|randomized) ;;
    *) die "无效 fp: ${FP}" ;;
  esac
fi

if [[ "$ACTION" == "install" ]]; then
  [[ "$PORT" =~ ^[0-9]+$ ]] && (( 10#$PORT >= 1 && 10#$PORT <= 65535 )) || die "无效端口: ${PORT}"
  PORT=$((10#$PORT))
  [[ -z "$UUID" ]] || [[ "$UUID" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]] || die "无效 UUID: ${UUID}"
  [[ "$SNI" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || die "无效 SNI: ${SNI}"
fi

require_root() {
  [[ "${EUID:-$(id -u)}" -eq 0 ]] || die "需要 root 权限"
}

check_env() {
  require_root
  [[ "$(uname -s)" == "Linux" ]] || die "仅支持 Linux"
  command -v systemctl >/dev/null 2>&1 || die "未找到 systemctl"
}

prepare_tmp() {
  mkdir -p "$DIR"
  chmod 700 "$DIR"
  rm -rf "$TMP"
  mkdir -p "$TMP"
  export TMPDIR="$TMP"
  trap 'rm -rf "$TMP"' EXIT
}

install_deps() {
  local miss=() c
  for c in curl unzip openssl; do command -v "$c" >/dev/null 2>&1 || miss+=("$c"); done
  [[ ${#miss[@]} -gt 0 ]] || return 0
  log "安装依赖: ${miss[*]}"
  if command -v apt-get >/dev/null 2>&1; then apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${miss[@]}"
  elif command -v dnf >/dev/null 2>&1; then dnf install -y "${miss[@]}"
  elif command -v yum >/dev/null 2>&1; then yum install -y "${miss[@]}"
  elif command -v pacman >/dev/null 2>&1; then pacman -Sy --noconfirm "${miss[@]}"
  elif command -v zypper >/dev/null 2>&1; then zypper --non-interactive install "${miss[@]}"
  else die "请手动安装: ${miss[*]}"; fi
}

download_xray() {
  local arch url zip expect actual
  case "$(uname -m)" in
    x86_64|amd64) arch="64" ;;
    aarch64|arm64) arch="arm64-v8a" ;;
    armv7l|armv7) arch="arm32-v7a" ;;
    riscv64) arch="riscv64" ;;
    *) die "不支持的架构: $(uname -m)" ;;
  esac
  zip="Xray-linux-${arch}.zip"
  url="https://github.com/XTLS/Xray-core/releases/latest/download"
  log "下载 ${zip}"
  curl -fsSL --retry 3 --connect-timeout 15 -o "${TMP}/xray.zip" "${url}/${zip}"
  curl -fsSL --retry 3 --connect-timeout 15 -o "${TMP}/xray.zip.dgst" "${url}/${zip}.dgst"
  expect="$(awk -F'= *' '/^SHA2-256=/ {print $2; exit}' "${TMP}/xray.zip.dgst" | tr -d '[:space:]')"
  [[ -n "$expect" ]] || die "解析校验文件失败"
  if command -v sha256sum >/dev/null 2>&1; then actual="$(sha256sum "${TMP}/xray.zip" | awk '{print $1}')"
  else actual="$(openssl dgst -sha256 "${TMP}/xray.zip" | awk '{print $NF}')"; fi
  [[ "$expect" == "$actual" ]] || die "SHA256 校验失败"
  unzip -q -o "${TMP}/xray.zip" xray -d "$TMP"
  chmod 755 "${TMP}/xray"
  rm -f "${TMP}/xray.zip" "${TMP}/xray.zip.dgst"
}

place_bin() {
  systemctl is-active --quiet xray 2>/dev/null && systemctl stop xray
  mv -f "${TMP}/xray" "$BIN"
}

start_xray() {
  systemctl restart xray
  sleep 1
  systemctl is-active --quiet xray || { journalctl -u xray -n 20 --no-pager >&2 || true; die "xray 启动失败"; }
}

enable_bbr() {
  [[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)" == "bbr" ]] && return 0
  sysctl -w net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1 || return 0
  mkdir -p /etc/sysctl.d
  printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' > "$BBR_CONF"
  log "已启用 BBR"
}

parse_keys() {
  PRIV=""; PUB=""
  local line k v
  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ "$line" == *:* ]] || continue
    k="${line%%:*}"
    v="$(printf '%s' "${line#*:}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
    case "$k" in
      "Private key"|"PrivateKey") PRIV="$v" ;;
      "Public key"|"PublicKey"|"Password"|"Password (PublicKey)") PUB="$v" ;;
    esac
  done <<< "$1"
  [[ -n "$PRIV" && -n "$PUB" ]] || die "解析 x25519 密钥失败"
}

get_ip() {
  local ip="" url
  for url in "https://api.ipify.org" "https://ifconfig.me/ip"; do
    ip="$(curl -4fsSL --connect-timeout 5 "$url" 2>/dev/null || true)"
    [[ -n "$ip" ]] && break
  done
  [[ -n "$ip" ]] || ip="$(curl -6fsSL --connect-timeout 5 https://api64.ipify.org 2>/dev/null || true)"
  ip="$(printf '%s' "$ip" | tr -d '[:space:]')"
  printf '%s' "${ip:-YOUR_SERVER_IP}"
}

print_nodes() {
  local port="$1" uuid="$2" sni="$3" fp="$4" pub="$5" sid="$6" ip host uri
  ip="$(get_ip)"
  [[ "$ip" == *:* ]] && host="[${ip}]" || host="$ip"
  uri="vless://${uuid}@${host}:${port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${sni}&fp=${fp}&pbk=${pub}&sid=${sid}&type=tcp#xray-reality"

  cat <<EOF

[v2ray]
${uri}

[mihomo]
- name: xray-reality
  type: vless
  server: "${ip}"
  port: ${port}
  uuid: ${uuid}
  network: tcp
  tls: true
  udp: true
  flow: xtls-rprx-vision
  servername: ${sni}
  client-fingerprint: ${fp}
  reality-opts:
    public-key: ${pub}
    short-id: "${sid}"
    support-x25519mlkem768: true

[sing-box]
{
  "type": "vless",
  "tag": "xray-reality",
  "server": "${ip}",
  "server_port": ${port},
  "uuid": "${uuid}",
  "flow": "xtls-rprx-vision",
  "tls": {
    "enabled": true,
    "server_name": "${sni}",
    "utls": {
      "enabled": true,
      "fingerprint": "${fp}"
    },
    "reality": {
      "enabled": true,
      "public_key": "${pub}",
      "short_id": "${sid}"
    }
  }
}

EOF
}

do_uninstall() {
  require_root
  if command -v systemctl >/dev/null 2>&1; then
    systemctl is-active --quiet xray 2>/dev/null && systemctl stop xray || true
    systemctl is-enabled --quiet xray 2>/dev/null && systemctl disable xray || true
  fi
  rm -f "$SVC_LINK" "$BBR_CONF" && (command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload || true)
  rm -rf "$DIR"
  log "已卸载"
}

do_upgrade() {
  check_env
  [[ -f "$CFG" ]] || die "未找到 ${CFG}"
  install_deps
  prepare_tmp
  download_xray
  log "校验现有配置"
  "${TMP}/xray" run -test -config "$CFG" || die "新版本与现有配置不兼容，已取消升级"
  place_bin
  start_xray
  log "已升级: $("$BIN" version | head -n 1)"
}

do_info() {
  require_root
  [[ -f "$CFG" ]] || die "未找到 ${CFG}"
  [[ -x "$BIN" ]] || die "未找到 ${BIN}"
  local flat port uuid sni priv sid
  flat="$(tr -d '\r\n' < "$CFG")"
  port="$(printf '%s' "$flat" | sed -nE 's/.*"port"[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p')"
  uuid="$(printf '%s' "$flat" | sed -nE 's/.*"id"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p')"
  sni="$(printf '%s' "$flat" | sed -nE 's/.*"serverNames"[[:space:]]*:[[:space:]]*\[[[:space:]]*"([^"]+)".*/\1/p')"
  priv="$(printf '%s' "$flat" | sed -nE 's/.*"privateKey"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p')"
  sid="$(printf '%s' "$flat" | sed -nE 's/.*"shortIds"[[:space:]]*:[[:space:]]*\[[[:space:]]*"([^"]*)".*/\1/p')"
  [[ -n "$port" && -n "$uuid" && -n "$sni" && -n "$priv" ]] || die "解析 ${CFG} 失败"
  parse_keys "$("$BIN" x25519 -i "$priv")"
  print_nodes "$port" "$uuid" "$sni" "$FP" "$PUB" "$sid"
}

do_install() {
  check_env
  install_deps
  local sid
  prepare_tmp
  download_xray

  [[ -n "$UUID" ]] || UUID="$("${TMP}/xray" uuid)"
  sid="$(openssl rand -hex 8)"
  parse_keys "$("${TMP}/xray" x25519)"

  cat > "${TMP}/config.json" <<EOF
{"log":{"loglevel":"warning","access":"none"},"inbounds":[{"listen":"0.0.0.0","port":${PORT},"protocol":"vless","settings":{"clients":[{"id":"${UUID}","flow":"xtls-rprx-vision"}],"decryption":"none"},"streamSettings":{"network":"tcp","security":"reality","realitySettings":{"show":false,"target":"${SNI}:443","xver":0,"serverNames":["${SNI}"],"privateKey":"${PRIV}","shortIds":["${sid}"]}}}],"outbounds":[{"protocol":"freedom"}]}
EOF
  "${TMP}/xray" run -test -config "${TMP}/config.json" || die "配置校验失败"
  place_bin
  chmod 600 "${TMP}/config.json" && mv -f "${TMP}/config.json" "$CFG"

  cat > "$SVC" <<EOF
[Unit]
Description=Xray Service
After=network-online.target nss-lookup.target
Wants=network-online.target
[Service]
Type=simple
WorkingDirectory=${DIR}
ExecStart=${BIN} run -config ${CFG}
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576
NoNewPrivileges=true
CapabilityBoundingSet=CAP_NET_BIND_SERVICE CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_BIND_SERVICE CAP_NET_ADMIN
[Install]
WantedBy=multi-user.target
EOF
  chmod 644 "$SVC"
  ln -sf "$SVC" "$SVC_LINK"
  systemctl daemon-reload
  systemctl enable xray >/dev/null 2>&1 || true
  start_xray
  enable_bbr

  print_nodes "$PORT" "$UUID" "$SNI" "$FP" "$PUB" "$sid"
}

case "$ACTION" in
  install) do_install ;;
  info) do_info ;;
  upgrade) do_upgrade ;;
  uninstall) do_uninstall ;;
esac
