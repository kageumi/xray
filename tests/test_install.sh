#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# shellcheck source=../install.sh
source "${REPO_ROOT}/install.sh"

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '[PASS] %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '[FAIL] %s\n' "$1" >&2
}

assert_eq() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$name"
  else
    fail "$name (expected: '${expected}', actual: '${actual}')"
  fi
}

assert_ok() {
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    pass "$name"
  else
    fail "$name (expected success, got failure)"
  fi
}

assert_fail() {
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    fail "$name (expected failure, got success)"
  else
    pass "$name"
  fi
}

# 1. 默认参数测试
reset_defaults
assert_ok "parse_args defaults" parse_args
assert_eq "default PORT" "443" "$PORT"
assert_eq "default UUID empty (auto)" "" "$UUID"
assert_eq "default SNI" "itunes.apple.com" "$SNI"
assert_eq "default DEST follows SNI" "itunes.apple.com:443" "$DEST"
assert_eq "default FP" "chrome" "$FP"
assert_eq "default ALLOW_BT" "0" "$ALLOW_BT"
assert_eq "default ENABLE_BBR" "0" "$ENABLE_BBR"
assert_eq "default INSTALL_DIR" "/root/xray" "$INSTALL_DIR"

# 2. 自定义短参数与长参数覆盖
reset_defaults
assert_ok "parse_args short overrides" parse_args -p 8443 -u 11111111-2222-3333-4444-555555555555 -s www.apple.com -f safari
assert_eq "short PORT" "8443" "$PORT"
assert_eq "short UUID" "11111111-2222-3333-4444-555555555555" "$UUID"
assert_eq "short SNI" "www.apple.com" "$SNI"
assert_eq "short DEST auto" "www.apple.com:443" "$DEST"
assert_eq "short FP" "safari" "$FP"

reset_defaults
assert_ok "parse_args long overrides" parse_args \
  --port 2053 \
  --sni www.microsoft.com \
  --dest www.microsoft.com:443 \
  --fp firefox \
  --short-id 0123456789abcdef \
  --ip 1.2.3.4 \
  --tag "my node" \
  --allow-bt \
  --bbr
assert_eq "long PORT" "2053" "$PORT"
assert_eq "long DEST" "www.microsoft.com:443" "$DEST"
assert_eq "long SHORT_ID" "0123456789abcdef" "$SHORT_ID"
assert_eq "long ALLOW_BT" "1" "$ALLOW_BT"
assert_eq "long ENABLE_BBR" "1" "$ENABLE_BBR"

# 3. 非法参数拦截
reset_defaults
assert_fail "reject port 0" parse_args -p 0
reset_defaults
assert_fail "reject port 70000" parse_args -p 70000
reset_defaults
assert_fail "reject port abc" parse_args -p abc
reset_defaults
assert_fail "reject invalid uuid" parse_args -u not-a-uuid
reset_defaults
assert_fail "reject invalid sni" parse_args -s "bad sni;rm"
reset_defaults
assert_fail "reject invalid dest" parse_args -d "itunes.apple.com"
reset_defaults
assert_fail "reject invalid fp" parse_args -f unknown-browser
reset_defaults
assert_fail "reject short-id odd length" parse_args --short-id abc
reset_defaults
assert_fail "reject short-id non-hex" parse_args --short-id zzzz
reset_defaults
assert_fail "reject short-id too long" parse_args --short-id 0123456789abcdef00

# 4. 架构映射测试
assert_eq "arch x86_64" "64" "$(detect_arch x86_64)"
assert_eq "arch aarch64" "arm64-v8a" "$(detect_arch aarch64)"
assert_eq "arch armv7l" "arm32-v7a" "$(detect_arch armv7l)"
assert_eq "arch riscv64" "riscv64" "$(detect_arch riscv64)"
assert_fail "arch unsupported" detect_arch mips64

# 5. 新旧版本 xray x25519 输出解析测试
legacy_out=$'Private key: PRIV_LEGACY\nPublic key: PUB_LEGACY'
assert_ok "parse x25519 legacy" parse_x25519_output "$legacy_out"
assert_eq "legacy PRIVATE_KEY" "PRIV_LEGACY" "$PRIVATE_KEY"
assert_eq "legacy PUBLIC_KEY" "PUB_LEGACY" "$PUBLIC_KEY"

v25_out=$'PrivateKey: PRIV_V25\nPassword: PUB_V25\nHash32: HASH_VAL'
assert_ok "parse x25519 v25" parse_x25519_output "$v25_out"
assert_eq "v25 PRIVATE_KEY" "PRIV_V25" "$PRIVATE_KEY"
assert_eq "v25 PUBLIC_KEY" "PUB_V25" "$PUBLIC_KEY"

v26_out=$'PrivateKey: PRIV_V26\nPassword (PublicKey): PUB_V26\nHash32: HASH_VAL'
assert_ok "parse x25519 v26" parse_x25519_output "$v26_out"
assert_eq "v26 PRIVATE_KEY" "PRIV_V26" "$PRIVATE_KEY"
assert_eq "v26 PUBLIC_KEY" "PUB_V26" "$PUBLIC_KEY"

assert_fail "parse x25519 malformed" parse_x25519_output "garbage output"

# 6. config.json 生成与结构校验
cfg_block="$(render_config_json 443 "11111111-2222-3333-4444-555555555555" "itunes.apple.com:443" "itunes.apple.com" "PRIVKEY123" "0123456789abcdef" 0)"
assert_ok "config_block valid json" python3 -c '
import json, sys
data = json.loads(sys.argv[1])
assert data["log"]["access"] == "none"
ib = data["inbounds"][0]
assert ib["port"] == 443
assert ib["settings"]["clients"][0]["flow"] == "xtls-rprx-vision"
rs = ib["streamSettings"]["realitySettings"]
assert rs["dest"] == "itunes.apple.com:443"
assert rs["serverNames"] == ["itunes.apple.com"]
assert rs["shortIds"] == ["0123456789abcdef"]
assert "" not in rs["shortIds"]
rules = data["routing"]["rules"]
assert any(r.get("ip") == ["geoip:private"] for r in rules)
assert any(r.get("protocol") == ["bittorrent"] for r in rules)
' "$cfg_block"

cfg_allow="$(render_config_json 8443 "11111111-2222-3333-4444-555555555555" "www.apple.com:443" "www.apple.com" "PRIVKEY123" "abcd" 1)"
assert_ok "config_allow_bt valid json" python3 -c '
import json, sys
data = json.loads(sys.argv[1])
ib = data["inbounds"][0]
assert ib["port"] == 8443
rules = data["routing"]["rules"]
assert any(r.get("ip") == ["geoip:private"] for r in rules)
assert not any(r.get("protocol") == ["bittorrent"] for r in rules)
' "$cfg_allow"

# 7. vless:// 分享链接测试 (IPv4 / IPv6 / URL 编码)
uri_v4="$(build_vless_uri "11111111-2222-3333-4444-555555555555" "203.0.113.10" "443" "itunes.apple.com" "chrome" "PUBKEY" "0123456789abcdef" "xray-reality")"
assert_eq "vless uri ipv4" \
  "vless://11111111-2222-3333-4444-555555555555@203.0.113.10:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=itunes.apple.com&fp=chrome&pbk=PUBKEY&sid=0123456789abcdef&type=tcp#xray-reality" \
  "$uri_v4"

uri_v6="$(build_vless_uri "11111111-2222-3333-4444-555555555555" "2001:db8::1" "443" "itunes.apple.com" "chrome" "PUBKEY" "0123456789abcdef" "my node")"
assert_eq "vless uri ipv6 and encoded tag" \
  "vless://11111111-2222-3333-4444-555555555555@[2001:db8::1]:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=itunes.apple.com&fp=chrome&pbk=PUBKEY&sid=0123456789abcdef&type=tcp#my%20node" \
  "$uri_v6"

uri_zh="$(build_vless_uri "11111111-2222-3333-4444-555555555555" "203.0.113.10" "443" "itunes.apple.com" "chrome" "PUBKEY" "abcd" "测试")"
assert_eq "vless uri chinese tag" \
  "vless://11111111-2222-3333-4444-555555555555@203.0.113.10:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=itunes.apple.com&fp=chrome&pbk=PUBKEY&sid=abcd&type=tcp#%E6%B5%8B%E8%AF%95" \
  "$uri_zh"

printf '\n结果: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
