# SSL Manager

独立的 Let's Encrypt SSL 证书管理工具，面向 Debian / Ubuntu，支持为 Hysteria2、VLESS/Xray 等服务部署证书。

## 一键安装

以 root 身份在服务器执行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Landman-Chio/ssl-manager/main/install.sh)
```

安装后使用简化命令：

```bash
sslm
```

也可以执行接口命令：

```bash
sslm --version
sslm --list
sslm --renew example.com
sslm --expiry /etc/ssl/acme/example.com/fullchain.pem
sslm --api-help
```

## 功能（v1.1.0）

- 安装、更新 acme.sh，并将 Let's Encrypt 设为默认 CA
- Cloudflare、阿里云 DNS、腾讯云 DNS API 凭据配置
- DNS API、HTTP Standalone、Webroot 方式申请证书
- 多域名及 DNS 验证泛域名证书申请
- 将证书部署到通用目录、Hysteria2 或 VLESS/Xray 节点目录
- 证书更新后按配置重启/重载服务
- 证书列表、手动续期、有效期查询
- 证书目录备份与恢复
- 运行状态与日志查看
- 提供有限 CLI 接口，便于其他管理面板集成

## 路径

| 项目 | 路径 |
|---|---|
| 主程序 | `/opt/ssl-manager/ssl-manager.sh` |
| 简化命令 | `/usr/local/bin/sslm` |
| DNS API 凭据 | `/etc/ssl-manager/providers.env` |
| 日志 | `/var/log/ssl-manager.log` |
| 证书备份 | `/var/backups/ssl-manager` |
| acme.sh | `/root/.acme.sh` |

DNS API 凭据文件仅 root 可读；不要将其上传到 Git 仓库或分享给他人。

## 注意事项

- 当前脚本目标系统为 Debian / Ubuntu，需 root 权限。
- HTTP Standalone 验证要求 TCP 80 端口可用；Webroot 验证要求域名网站可从公网访问。
- 泛域名必须使用 DNS API 验证。
- DNS API Token 建议仅授予对应 DNS 区域的最小必要权限。
- 删除 acme.sh 证书记录不会自动删除已经部署到服务目录的证书文件。
- 目前完成的是脚本功能框架与静态语法检查；不同 DNS 服务商的实际签发、自动续期及服务重载仍需在目标服务器逐项验收。请先用测试域名验证，再用于生产服务。

## 版本

- v1.0.0：基础证书签发、安装、续期、列表、删除与有效期查询。
- v1.1.0：独立管理目录、DNS API 凭据持久化、多域名/泛域名、Hysteria2/VLESS 部署、备份恢复及 CLI 接口。
