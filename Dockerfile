# syntax=docker/dockerfile:1.7

FROM node:22-bookworm-slim AS base
ENV PNPM_HOME="/pnpm"
ENV PATH="$PNPM_HOME:$PATH"
RUN corepack enable && corepack prepare pnpm@10.28.0 --activate
WORKDIR /app

# Stage 1: build the Taro H5 client bundle
FROM base AS build-client
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml .npmrc tsconfig.base.json ./
COPY packages/shared/package.json packages/shared/
COPY packages/client/package.json packages/client/
COPY packages/server/package.json packages/server/
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile --filter @days/client...
COPY packages/shared packages/shared
COPY packages/client packages/client
RUN pnpm --filter @days/client build:h5

# Stage 2: install production dependencies for the server (including native modules)
FROM base AS prod-deps
RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 make g++ \
    && rm -rf /var/lib/apt/lists/*
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml .npmrc ./
COPY packages/shared/package.json packages/shared/
COPY packages/server/package.json packages/server/
COPY packages/client/package.json packages/client/
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile --prod --filter @days/server...

# Stage 3: minimal runtime image
FROM node:22-bookworm-slim AS runtime
ENV NODE_ENV=production
ENV HOST=0.0.0.0
ENV PORT=8787
ENV DATA_DIR=/data
ENV CLIENT_DIST=/app/packages/client/dist
WORKDIR /app

COPY package.json pnpm-workspace.yaml tsconfig.base.json ./
COPY packages/shared ./packages/shared
COPY packages/server ./packages/server
COPY --from=prod-deps /app/node_modules ./node_modules
COPY --from=prod-deps /app/packages/server/node_modules ./packages/server/node_modules
COPY --from=build-client /app/packages/client/dist ./packages/client/dist

# Convenience command for scheduled backups (e.g., TrueNAS Cron Job: `docker exec days days-backup`)
RUN printf '#!/bin/sh\nset -e\nexport BACKUP_DIR="${BACKUP_DIR:-/backup}"\nexec /app/packages/server/node_modules/.bin/tsx /app/packages/server/scripts/backup.ts\n' > /usr/local/bin/days-backup \
    && chmod +x /usr/local/bin/days-backup \
    && mkdir -p /data /backup

VOLUME ["/data", "/backup"]
EXPOSE 8787

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "const http = require('node:http'); const req = http.get({ hostname: '127.0.0.1', port: Number(process.env.PORT || 8787), path: '/api/status' }, (res) => process.exit(res.statusCode === 200 ? 0 : 1)); req.on('error', () => process.exit(1));"

CMD ["/app/packages/server/node_modules/.bin/tsx", "packages/server/src/index.ts"]
