# TrueNAS SCALE 部署指南

本项目通过 GitHub Actions 自动构建 Docker 镜像并推送到 GitHub Container Registry（`ghcr.io/kabu1204/days`），无需在本地或 NAS 上编译。

## 1. 触发 GitHub Actions 构建镜像

1. 将包含 `Dockerfile` 和 `.github/workflows/docker.yml` 的代码推送到 GitHub `main` 分支（或在仓库的 **Actions** 页面手动点 **Run workflow**）。
2. 工作流会先运行 `pnpm typecheck` 与 `pnpm test`，通过后自动构建 `linux/amd64` 镜像并推送为 `ghcr.io/kabu1204/days:latest`。
3. 如果仓库是 **Private**，生成的 GHCR Package 默认也是私有的，TrueNAS 拉取镜像前需要在 NAS 上登录一次 GHCR（使用带 `read:packages` 权限的 GitHub Personal Access Token）：
   ```bash
   echo "<YOUR_GITHUB_PAT>" | docker login ghcr.io -u kabu1204 --password-stdin
   ```
   （如果仓库或 Package 设为 Public，则无需登录。）

## 2. 在 TrueNAS 上准备存储目录

建议在存储池里创建两个独立的 ZFS Dataset：

- `/mnt/<pool>/apps/days/data`：存放 SQLite 数据库（`days.sqlite`）、照片原图与浏览图（`files/`）、地图瓦片（`tiles/`）。
- `/mnt/<pool>/backups/days`：存放定时一致性备份。

## 3. 使用 Compose 部署

在 TrueNAS SCALE（24.10+ 的 **Apps → Discover Apps → Custom App → Install via YAML**，或 Dockge / Portainer）中粘贴 `compose.yaml`，并将 `volumes` 改成上面创建的真实路径：

```yaml
    volumes:
      - /mnt/<pool>/apps/days/data:/data
      - /mnt/<pool>/backups/days:/backup
```

关键环境变量说明：

| 变量 | 建议值 | 说明 |
|---|---|---|
| `COOKIE_SECURE` | HTTPS 反代后设为 `1`，纯内网 HTTP 测试设 `0` | 控制会话 Cookie 是否仅在 HTTPS 下发送 |
| `SETUP_TOKEN` | 首次上线可填随机字符串 | 防止未初始化前被他人抢先创建第一个账号，初始化完成后可清空 |
| `MAX_UPLOAD_MB` | `60` | 单张照片上传上限；反代（如 Nginx）需同步放开体积限制（例如 `client_max_body_size 64m;`） |
| `MAP_TILES` | 留空或填文件名 | 留空自动使用 `data/tiles/` 下第一个 `.pmtiles` 文件 |

## 4. 放入地图瓦片（可选，随时可补）

用 `pmtiles` 切出常去地区的瓦片后，直接复制到 `/mnt/<pool>/apps/days/data/tiles/` 目录即可生效，无需重启容器。

## 5. 配置每日一致性备份与异地容灾

镜像内置了 `days-backup` 命令，会在服务运行时通过 SQLite `VACUUM INTO` 生成一致性数据库副本，并增量同步照片文件到 `/backup`。

1. 在 TrueNAS 的 **System → Advanced Settings → Cron Jobs** 中新增一条每日定时任务（如凌晨 3:00）：
   ```bash
   docker exec days days-backup
   ```
2. 在 **Data Protection** 中为 `/mnt/<pool>/backups/days` 开启：
   - **Periodic Snapshot Tasks**：保留本地历史快照。
   - **Cloud Sync Tasks**：加密同步到云端对象存储（如 Cloudflare R2 / Backblaze B2 等）作为异地副本。

## 6. 后续更新镜像

代码合入 `main` 且 GitHub Actions 构建完成后，在 TrueNAS 中重新拉取 `ghcr.io/kabu1204/days:latest` 并重建容器即可，`/data` 中的数据会完整保留。
