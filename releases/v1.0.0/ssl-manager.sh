#!/usr/bin/env bash
# SSL Manager v1.0.0
# Let's Encrypt certificate issue / install / renew / list / delete
# Supported: Debian / Ubuntu (systemd recommended)
set -Eeuo pipefail

VERSION="1.0.0"
ACME_HOME="${HOME}/.acme.sh"
DEFAULT_CERT_DIR="/etc/ssl/acme"
LOG_FILE="/var/log/ssl-manager.log"

if [[ $EUID -ne 0 ]]; then
  echo "请使用 root 运行：sudo bash $0"
  exit 1
fi

mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 600 "$LOG_FILE"

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG_FILE"; }
pause() { read -r -p "按回车键继续..." _; }
ask() { local prompt="$1" __var="$2" value; read -r -p "$prompt" value; printf -v "$__var" '%s' "$value"; }
need_acme() {
  if [[ ! -x "$ACME_HOME/acme.sh" ]]; then
    echo "尚未安装 acme.sh，请先选择菜单 1。"
    return 1
  fi
}
valid_domain() {
  [[ "$1" =~ ^\*\.[A-Za-z0-9.-]+$ || "$1" =~ ^[A-Za-z0-9.-]+$ ]]
}
install_deps() {
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y curl socat cron openssl ca-certificates
    systemctl enable --now cron 2>/dev/null || true
  else
    echo "当前脚本第一版仅支持 Debian / Ubuntu。"
    return 1
  fi
}
install_acme() {
  install_deps
  if [[ ! -x "$ACME_HOME/acme.sh" ]]; then
    curl -fsSL https://get.acme.sh | sh
  fi
  "$ACME_HOME/acme.sh" --set-default-ca --server letsencrypt
  "$ACME_HOME/acme.sh" --upgrade --auto-upgrade
  log "acme.sh 安装/更新完成。"
}
issue_standalone() {
  need_acme || return
  local domain email
  ask "输入域名（例如 example.com）：" domain
  valid_domain "$domain" || { echo "域名格式不正确。"; return 1; }
  ask "输入通知邮箱：" email
  [[ "$email" == *@*.* ]] || { echo "邮箱格式不正确。"; return 1; }
  echo "注意：Standalone 验证需要临时占用 TCP 80 端口。"
  "$ACME_HOME/acme.sh" --register-account -m "$email" --server letsencrypt
  "$ACME_HOME/acme.sh" --issue --server letsencrypt -d "$domain" --standalone
  log "已申请证书：$domain"
}
issue_webroot() {
  need_acme || return
  local domain email webroot
  ask "输入域名：" domain
  valid_domain "$domain" || { echo "域名格式不正确。"; return 1; }
  ask "输入通知邮箱：" email
  ask "输入网站根目录（例如 /var/www/html）：" webroot
  [[ -d "$webroot" ]] || { echo "目录不存在：$webroot"; return 1; }
  "$ACME_HOME/acme.sh" --register-account -m "$email" --server letsencrypt
  "$ACME_HOME/acme.sh" --issue --server letsencrypt -d "$domain" -w "$webroot"
  log "已申请证书：$domain"
}
issue_dns() {
  need_acme || return
  local domain email plugin varname secret
  ask "输入域名（支持主域名或泛域名，例如 *.example.com）：" domain
  valid_domain "$domain" || { echo "域名格式不正确。"; return 1; }
  ask "输入通知邮箱：" email
  echo "输入 acme.sh DNS 插件名，例如 dns_cf（详见 acme.sh DNS API 文档）。"
  ask "DNS 插件名：" plugin
  [[ "$plugin" =~ ^dns_[a-zA-Z0-9_]+$ ]] || { echo "插件名格式不正确。"; return 1; }
  echo "按插件要求设置 API 环境变量。可逐项输入，空变量名结束。"
  echo "示例 Cloudflare：变量名 CF_Token，变量值为 API Token。"
  while true; do
    ask "环境变量名（结束请直接回车）：" varname
    [[ -z "$varname" ]] && break
    [[ "$varname" =~ ^[A-Z][A-Z0-9_]*$ ]] || { echo "变量名格式不正确。"; continue; }
    read -r -s -p "变量值（输入不回显）：" secret; echo
    export "$varname=$secret"
    unset secret
  done
  "$ACME_HOME/acme.sh" --register-account -m "$email" --server letsencrypt
  "$ACME_HOME/acme.sh" --issue --server letsencrypt -d "$domain" --dns "$plugin"
  log "已通过 DNS API 申请证书：$domain"
}
install_certificate() {
  need_acme || return
  local domain certdir reloadcmd input_dir
  ask "输入已签发证书的域名：" domain
  certdir="${DEFAULT_CERT_DIR}/${domain}"
  ask "证书安装目录（回车使用 ${certdir}）：" input_dir
  [[ -n "${input_dir:-}" ]] && certdir="$input_dir"
  mkdir -p "$certdir"
  chmod 700 "$certdir"
  echo "可选：输入证书更新后的重载命令，例如 systemctl reload nginx"
  ask "重载命令（没有则留空）：" reloadcmd
  local -a args=(--install-cert -d "$domain" --key-file "$certdir/privkey.pem" --fullchain-file "$certdir/fullchain.pem")
  [[ -n "$reloadcmd" ]] && args+=(--reloadcmd "$reloadcmd")
  "$ACME_HOME/acme.sh" "${args[@]}"
  chmod 600 "$certdir/privkey.pem"
  chmod 644 "$certdir/fullchain.pem"
  log "证书已安装到：$certdir"
  echo "证书文件：$certdir/fullchain.pem"
  echo "私钥文件：$certdir/privkey.pem"
}
list_certificates() { need_acme || return; "$ACME_HOME/acme.sh" --list; }
renew_certificate() {
  need_acme || return
  local domain choice
  ask "输入要续期的域名：" domain
  ask "强制续期？输入 y 强制，否则按正常规则续期 [y/N]：" choice
  if [[ "$choice" == "y" || "$choice" == "Y" ]]; then "$ACME_HOME/acme.sh" --renew -d "$domain" --force
  else "$ACME_HOME/acme.sh" --renew -d "$domain"; fi
  log "续期任务已执行：$domain"
}
delete_certificate() {
  need_acme || return
  local domain confirm
  ask "输入要删除的域名：" domain
  ask "确认删除 $domain 的 acme.sh 证书记录？输入 DELETE：" confirm
  [[ "$confirm" == "DELETE" ]] || { echo "已取消。"; return; }
  "$ACME_HOME/acme.sh" --remove -d "$domain"
  log "已移除证书记录：$domain（不会自动删除已安装的证书文件）"
}
show_expiry() {
  local cert
  ask "输入证书 fullchain.pem 路径：" cert
  [[ -f "$cert" ]] || { echo "文件不存在。"; return 1; }
  openssl x509 -in "$cert" -noout -subject -issuer -dates
}
menu() {
  clear 2>/dev/null || true
  echo "======================================"
  echo "       SSL Manager v${VERSION}"
  echo "  Let's Encrypt 证书一键管理工具"
  echo "======================================"
  echo " 1. 安装 / 更新 acme.sh"
  echo " 2. HTTP Standalone 申请证书（占用 80 端口）"
  echo " 3. Webroot 方式申请证书"
  echo " 4. DNS API 方式申请证书（支持泛域名）"
  echo " 5. 安装 / 部署证书到指定目录"
  echo " 6. 查看证书列表"
  echo " 7. 手动续期证书"
  echo " 8. 查看证书有效期"
  echo " 9. 删除证书记录"
  echo " 0. 退出"
  echo "--------------------------------------"
  read -r -p "请选择 [0-9]：" choice
  case "$choice" in
    1) install_acme ;; 2) issue_standalone ;; 3) issue_webroot ;; 4) issue_dns ;;
    5) install_certificate ;; 6) list_certificates ;; 7) renew_certificate ;;
    8) show_expiry ;; 9) delete_certificate ;; 0) exit 0 ;; *) echo "无效选项。" ;;
  esac
}
while true; do menu; pause; done
