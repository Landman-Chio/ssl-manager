#!/usr/bin/env bash
# SSL Manager v1.1.0
# Standalone SSL manager + Hysteria2/VLESS deployment interface.
# Debian / Ubuntu, root required.
set -Eeuo pipefail
IFS=$'\n\t'
umask 077

VERSION="1.1.0"
BASE_DIR="/opt/ssl-manager"
CONFIG_DIR="/etc/ssl-manager"
STATE_DIR="/var/lib/ssl-manager"
BACKUP_DIR="/var/backups/ssl-manager"
ACME_HOME="/root/.acme.sh"
PROVIDER_ENV="${CONFIG_DIR}/providers.env"
LOG_FILE="/var/log/ssl-manager.log"
DEFAULT_CERT_DIR="/etc/ssl/acme"
SCRIPT_PATH="$(readlink -f "$0")"

if [[ ${EUID} -ne 0 ]]; then
  echo "请使用 root 运行：sudo bash $0"
  exit 1
fi

mkdir -p "$BASE_DIR" "$CONFIG_DIR" "$STATE_DIR" "$BACKUP_DIR" "$(dirname "$LOG_FILE")"
chmod 700 "$CONFIG_DIR" "$STATE_DIR" "$BACKUP_DIR"
touch "$LOG_FILE"
chmod 600 "$LOG_FILE"
[[ -f "$PROVIDER_ENV" ]] || { install -m 600 /dev/null "$PROVIDER_ENV"; }

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG_FILE"; }
pause() { read -r -p "按回车键继续..." _; }
ask() { local __v="$1" __p="$2" __x; read -r -p "$__p" __x; printf -v "$__v" '%s' "$__x"; }
die() { echo "错误：$*" >&2; return 1; }
need_acme() {
  [[ -x "${ACME_HOME}/acme.sh" ]] || { echo "请先执行菜单 1 安装 acme.sh。"; return 1; }
}
valid_domain() {
  local d="${1#\*.}"
  [[ "$d" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] &&
    [[ "$d" != *..* ]] && [[ ${#d} -le 253 ]]
}
split_domains() {
  local raw="$1" item
  raw="${raw//,/ }"
  IFS=' ' read -r -a DOMAIN_ARRAY <<< "$raw"
  ( ${#DOMAIN_ARRAY[@]} > 0 ) || return 1
  for item in "${DOMAIN_ARRAY[@]}"; do valid_domain "$item" || die "域名格式不正确：$item" || return 1; done
}
install_deps() {
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y curl socat openssl cron ca-certificates
    systemctl enable --now cron 2>/dev/null || true
  else die "当前版本支持 Debian / Ubuntu。"; fi
}
install_acme() {
  install_deps
  if [[ ! -x "${ACME_HOME}/acme.sh" ]]; then
    local email
    ask email "Let's Encrypt 通知邮箱："
    [[ "$email" == *@*.* ]] || die "邮箱格式不正确。"
    curl -fsSL https://get.acme.sh | sh -s email="$email"
  fi
  "${ACME_HOME}/acme.sh" --set-default-ca --server letsencrypt
  "${ACME_HOME}/acme.sh" --upgrade --auto-upgrade
  log "acme.sh 安装/更新完成。"
}
register_account() {
  local email="$1"
  [[ "$email" == *@*.* ]] || die "邮箱格式不正确。"
  "${ACME_HOME}/acme.sh" --register-account -m "$email" --server letsencrypt
}
save_provider_value() {
  local key="$1" value="$2" tmp
  tmp="$(mktemp)"
  if [[ -f "$PROVIDER_ENV" ]]; then grep -v "^\${key}=" "$PROVIDER_ENV" > "$tmp" || true; fi
  printf '%s=%q\n' "$key" "$value" >> "$tmp"
  install -m 600 "$tmp" "$PROVIDER_ENV"
  rm -f "$tmp"
}
configure_dns() {
  local provider key1 key2 v1 v2
  echo "DNS API 配置（密钥仅保存在 root 可读文件：$PROVIDER_ENV）"
  echo "1. Cloudflare"; echo "2. 阿里云 DNS"; echo "3. 腾讯云 DNS"
  ask provider "选择服务商 [1-3]："
  case "$provider" in
    1)
      echo "请创建具有 Zone:Read、DNS:Edit 权限的 Cloudflare API Token。"
      key1="CF_Token"; ask v1 "Cloudflare API Token："
      [[ -n "$v1" ]] || die "Token 不能为空。"
      save_provider_value "$key1" "$v1"; echo "已保存 Cloudflare 凭据。"
      ;;
    2)
      echo "请使用仅具备 DNS 管理权限的阿里云 RAM AccessKey。"
      key1="Ali_Key"; key2="Ali_Secret"
      ask v1 "AccessKey ID："; read -r -s -p "AccessKey Secret：" v2; echo
      [[ -n "$v1" && -n "$v2" ]] || die "密钥不能为空。"
      save_provider_value "$key1" "$v1"; save_provider_value "$key2" "$v2"
      ;;
    3)
      echo "请使用具有 DNSPod DNS 管理权限的腾讯云 API 密钥。"
      key1="Tencent_SecretId"; key2="Tencent_SecretKey"
      ask v1 "SecretId："; read -r -s -p "SecretKey：" v2; echo
      [[ -n "$v1" && -n "$v2" ]] || die "密钥不能为空。"
      save_provider_value "$key1" "$v1"; save_provider_value "$key2" "$v2"
      ;;
    *) die "无效选择。" ;;
  esac
  log "DNS API 凭据配置已更新。"
}
load_provider() {
  [[ -f "$PROVIDER_ENV" ]] || die "请先配置 DNS API。"
  set -a
  # shellcheck disable=SC1090
  source "$PROVIDER_ENV"
  set +a
}
issue_common() {
  need_acme || return
  local raw email method primary domain
  ask raw "输入域名，多个域名用逗号分隔（例如 example.com,www.example.com）："
  split_domains "$raw" || return
  primary="${DOMAIN_ARRAY[0]}"
  ask email "Let's Encrypt 通知邮箱："
  register_account "$email"
  echo "验证方式：1. Cloudflare DNS  2. 阿里云 DNS  3. 腾讯云 DNS  4. Standalone HTTP  5. Webroot"
  ask method "选择验证方式 [1-5]："
  local -a args=(--issue --server letsencrypt)
  for domain in "${DOMAIN_ARRAY[@]}"; do args+=(-d "$domain"); done
  case "$method" in
    1) load_provider; [[ -n "${CF_Token:-}" ]] || die "未配置 Cloudflare Token。"; args+=(--dns dns_cf) ;;
    2) load_provider; [[ -n "${Ali_Key:-}" && -n "${Ali_Secret:-}" ]] || die "未配置阿里云密钥。"; args+=(--dns dns_ali) ;;
    3) load_provider; [[ -n "${Tencent_SecretId:-}" && -n "${Tencent_SecretKey:-}" ]] || die "未配置腾讯云密钥。"; args+=(--dns dns_tencent) ;;
    4)
      [[ "$primary" != \*.* ]] || die "泛域名必须使用 DNS 验证。"
      args+=(--standalone); echo "Standalone 验证需要 TCP 80 端口空闲。"
      ;;
    5)
      [[ "$primary" != \*.* ]] || die "泛域名必须使用 DNS 验证。"
      local webroot; ask webroot "网站根目录："
      [[ -d "$webroot" ]] || die "网站根目录不存在。"
      args+=(-w "$webroot")
      ;;
    *) die "无效验证方式。" ;;
  esac
  "${ACME_HOME}/acme.sh" "${args[@]}"
  log "证书申请命令执行完成：${DOMAIN_ARRAY[*]}"
  echo "主域名：$primary"; echo "安装证书请使用菜单 4。"
}
backup_dir() {
  local target="$1"
  if [[ -d "$target" && -n "$(find "$target" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]]; then
    local stamp="${BACKUP_DIR}/$(basename "$target")-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$stamp"; chmod 700 "$stamp"; cp -a "$target"/. "$stamp"/
    log "已备份旧证书目录：$stamp"
  fi
}
install_certificate() {
  need_acme || return
  local domain target service_type service_name reloadcmd
  ask domain "输入证书主域名（acme.sh 中的 -d 域名）："
  valid_domain "$domain" || die "域名格式不正确。"
  echo "部署目标：1. 通用目录  2. Hysteria2  3. VLESS/Xray"
  ask service_type "选择部署目标 [1-3]："
  case "$service_type" in
    1) target="${DEFAULT_CERT_DIR}/${domain}" ;;
    2|3) ask target "输入节点证书目录（例如 /etc/hysteria 或 /etc/xray/certs）："; [[ "$target" == /* ]] || die "必须使用绝对路径。" ;;
    *) die "无效选择。" ;;
  esac
  mkdir -p "$target"; chmod 700 "$target"; backup_dir "$target"
  local keyfile="${target}/privkey.pem" fullchain="${target}/fullchain.pem"
  local -a deploy_args=(--install-cert -d "$domain" --key-file "$keyfile" --fullchain-file "$fullchain")
  if [[ "$service_type" == "2" || "$service_type" == "3" ]]; then
    ask service_name "systemd 服务名称（例如 hysteria-server 或 xray；留空不自动重启）："
    if [[ -n "$service_name" ]]; then
      systemctl cat "$service_name" >/dev/null 2>&1 || die "找不到 systemd 服务：$service_name"
      reloadcmd="systemctl restart ${service_name}"; deploy_args+=(--reloadcmd "$reloadcmd")
    fi
  else
    ask reloadcmd "证书更新后的重载命令（可留空，例如 systemctl reload nginx）："
    [[ -n "$reloadcmd" ]] && deploy_args+=(--reloadcmd "$reloadcmd")
  fi
  "${ACME_HOME}/acme.sh" "${deploy_args[@]}"
  chmod 600 "$keyfile"; chmod 644 "$fullchain"
  log "证书部署完成：$target"
  echo "证书：$fullchain"; echo "私钥：$keyfile"
  echo "请将服务配置中的证书路径指向上述文件。"
}
list_certificates() { need_acme || return; "${ACME_HOME}/acme.sh" --list; }
renew_certificate() {
  need_acme || return
  local domain force
  ask domain "输入要续期的证书主域名："; ask force "强制续期？[y/N]："
  if [[ "$force" =~ ^[Yy]$ ]]; then "${ACME_HOME}/acme.sh" --renew -d "$domain" --force
  else "${ACME_HOME}/acme.sh" --renew -d "$domain"; fi
  log "续期任务已执行：$domain"
}
show_expiry() {
  local cert; ask cert "输入 fullchain.pem 路径："
  [[ -f "$cert" ]] || die "证书文件不存在。"
  openssl x509 -in "$cert" -noout -subject -issuer -dates
}
backup_list() { find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d -printf '%TY-%Tm-%Td %TH:%TM  %f\n' 2>/dev/null | sort -r || true; }
restore_backup() {
  local name target
  echo "可用备份："; backup_list
  ask name "输入要恢复的备份目录名称："
  [[ "$name" != */* && -d "${BACKUP_DIR}/${name}" ]] || die "备份目录不存在或名称非法。"
  ask target "输入恢复目标目录（绝对路径）："
  [[ "$target" == /* ]] || die "必须使用绝对路径。"
  mkdir -p "$target"; backup_dir "$target"
  cp -a "${BACKUP_DIR}/${name}/." "$target/"
  chmod 600 "$target/privkey.pem" 2>/dev/null || true
  log "已恢复备份 $name 到 $target"
}
remove_certificate() {
  need_acme || return
  local domain confirm
  ask domain "输入要移除的证书主域名："
  ask confirm "确认移除 $domain 的 acme.sh 记录？输入 REMOVE："
  [[ "$confirm" == "REMOVE" ]] || { echo "已取消。"; return; }
  "${ACME_HOME}/acme.sh" --remove -d "$domain"
  log "已移除 acme.sh 证书记录：$domain（已部署文件及备份不会自动删除）"
}
show_status() {
  echo "版本：$VERSION"
  echo "系统：$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-未知}")"
  echo "acme.sh：$( [[ -x "${ACME_HOME}/acme.sh" ]] && echo 已安装 || echo 未安装 )"
  echo "DNS 凭据文件：$PROVIDER_ENV"; echo "备份目录：$BACKUP_DIR"; echo "日志：$LOG_FILE"
  echo "定时续期："; crontab -l 2>/dev/null | grep -F acme.sh || echo "未发现 acme.sh cron 条目"
}
api_help() {
  cat <<EOF
SSL Manager CLI 接口（root）：
  $SCRIPT_PATH --version
  $SCRIPT_PATH --list
  $SCRIPT_PATH --renew DOMAIN
  $SCRIPT_PATH --expiry /path/to/fullchain.pem
这些命令可供后续 Web 面板通过受控 sudoers 规则调用。
注意：不要直接向 Web 服务开放 root shell；应使用白名单命令和参数校验。
EOF
}
menu() {
  clear 2>/dev/null || true
  echo "=========================================="
  echo "       SSL Manager v${VERSION}"
  echo " 独立证书管理 + Hysteria2/VLESS 部署"
  echo "=========================================="
  echo " 1. 安装 / 更新 acme.sh"
  echo " 2. 配置 DNS API（Cloudflare / 阿里云 / 腾讯云）"
  echo " 3. 申请证书（多域名 / 泛域名）"
  echo " 4. 安装 / 部署证书（通用 / Hysteria2 / VLESS）"
  echo " 5. 查看证书列表"
  echo " 6. 手动续期证书"
  echo " 7. 查看证书有效期"
  echo " 8. 查看 / 恢复证书备份"
  echo " 9. 删除证书记录"
  echo "10. 查看运行状态"
  echo " 0. 退出"
  echo "------------------------------------------"
  read -r -p "请选择：" choice
  case "$choice" in
    1) install_acme ;; 2) configure_dns ;; 3) issue_common ;; 4) install_certificate ;;
    5) list_certificates ;; 6) renew_certificate ;; 7) show_expiry ;;
    8) backup_list; echo; restore_backup ;; 9) remove_certificate ;; 10) show_status ;;
    0) exit 0 ;; *) echo "无效选项。" ;;
  esac
}
case "${1:-}" in
  --version) echo "$VERSION"; exit 0 ;;
  --list) need_acme; "${ACME_HOME}/acme.sh" --list; exit $? ;;
  --renew) [[ $# -eq 2 ]] || { echo "用法：$0 --renew DOMAIN"; exit 2; }; need_acme; "${ACME_HOME}/acme.sh" --renew -d "$2"; exit $? ;;
  --expiry) [[ $# -eq 2 && -f "$2" ]] || { echo "用法：$0 --expiry /path/to/fullchain.pem"; exit 2; }; openssl x509 -in "$2" -noout -subject -issuer -dates; exit $? ;;
  --api-help) api_help; exit 0 ;;
  "") ;;
  *) echo "未知参数。使用 --api-help 查看接口。"; exit 2 ;;
esac
while true; do menu; pause; done
