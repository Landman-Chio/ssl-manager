# Changelog

所有已发布版本均保留在 `releases/`，后续升级不覆盖历史版本。

## v1.1.0

- 增加独立 SSL Manager 管理目录与运行状态查询。
- 增加 Cloudflare、阿里云、腾讯云 DNS API 凭据配置。
- 增加多域名和泛域名申请流程。
- 增加 Hysteria2、VLESS/Xray 证书部署选项。
- 增加证书目录备份与恢复。
- 增加 CLI 接口：`--version`、`--list`、`--renew`、`--expiry`、`--api-help`。
- 增加 `sslm` 简化命令和一键安装脚本。

## v1.0.0

- 初始版本：acme.sh 安装、HTTP Standalone/Webroot/DNS API 申请、证书部署、续期、列表、删除和有效期查看。
