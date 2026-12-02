#!/usr/bin/env bash
set -Eeuo pipefail
VERSION="1.1.0"
REPO_RAW="https://raw.githubusercontent.com/Landman-Chio/ssl-manager/main"
INSTALL_DIR="/opt/ssl-manager"
BIN_DIR="/usr/local/bin"

if [[ "$EUID" -ne 0 ]]; then
  echo "请使用 root 运行：sudo bash $0"
  exit 1
fi
command -v curl >/dev/null 2>&1 || { echo "缺少 curl，请先安装 curl。"; exit 1; }
mkdir -p "$INSTALL_DIR" "$BIN_DIR"
tmp="$(mktemp)"
tmp_cmd="$(mktemp)"
trap 'rm -f "$tmp" "$tmp_cmd"' EXIT
curl -fL --retry 3 "$REPO_RAW/releases/v$VERSION/ssl-manager.sh" -o "$tmp"
curl -fL --retry 3 "$REPO_RAW/sslm" -o "$tmp_cmd"
bash -n "$tmp"
bash -n "$tmp_cmd"
install -m 750 "$tmp" "$INSTALL_DIR/ssl-manager.sh"
install -m 755 "$tmp_cmd" "$BIN_DIR/sslm"
echo "SSL Manager v$VERSION 安装完成。"
echo "以后直接输入：sslm"
echo "查看版本：sslm --version"
echo "查看 CLI：sslm --api-help"
