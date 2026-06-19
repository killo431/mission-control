# Mission Control — Production Deployment Guide

Complete production deployment plan for Mission Control with rg-codebase-engine integration.

## Table of Contents

1. [Prerequisites](#prerequisites)
2. [Environment Setup](#environment-setup)
3. [Docker Deployment](#docker-deployment)
4. [Manual Deployment](#manual-deployment)
5. [rg-codebase-engine Integration](#rg-codebase-engine-integration)
6. [Security Checklist](#security-checklist)
7. [Performance Tuning](#performance-tuning)
8. [Monitoring Setup](#monitoring-setup)
9. [Backup & Recovery](#backup--recovery)
10. [Scaling Strategies](#scaling-strategies)

---

## Prerequisites

### System Requirements

| Resource | Minimum | Recommended |
|----------|---------|-------------|
| CPU | 1 core | 2+ cores |
| RAM | 512MB | 2GB |
| Disk | 1GB free | 5GB+ (with backups) |
| OS | Linux x64 | Ubuntu 22.04+ / Debian 12+ |
| Node.js | >= 22 | 22 LTS |
| pnpm | 10.x | 10.29.3 |

### Required Software

```bash
# Core
node --version          # >= 22
pnpm --version          # >= 10

# Native compilation (better-sqlite3)
apt-get install -y python3 make g++

# Docker (optional, for containerized deployment)
docker --version        # >= 20.10
docker compose version  # >= 2.0

# For rg-codebase-engine
rg --version            # ripgrep
pwsh --version          # PowerShell Core 7+
```

### Install Dependencies

```bash
# Enable corepack for pnpm
corepack enable
corepack prepare pnpm@10.29.3 --activate

# Clone and install
git clone https://github.com/builderz-labs/mission-control.git
cd mission-control
pnpm install --frozen-lockfile
```

---

## Environment Setup

### 1. Generate Secure Credentials

```bash
bash scripts/generate-env.sh
chmod 600 .env
```

This generates `AUTH_PASS`, `API_KEY`, and `AUTH_SECRET` with cryptographically random values.

### 2. Configure Environment Variables

Edit `.env` with production values:

```bash
# === Essential ===
AUTH_USER=admin
AUTH_PASS=<strong-password>          # 12+ characters
API_KEY=<random-hex-32>              # Auto-generated above
AUTH_SECRET=<random-string>          # Auto-generated above

# === Network ===
MC_ALLOWED_HOSTS=mc.example.com,localhost
MC_COOKIE_SECURE=1
MC_COOKIE_SAMESITE=strict
MC_ENABLE_HSTS=1

# === OpenClaw Gateway ===
OPENCLAW_GATEWAY_HOST=127.0.0.1
OPENCLAW_GATEWAY_PORT=18789
OPENCLAW_GATEWAY_TOKEN=<gateway-token>

# === Browser Gateway (for remote access) ===
NEXT_PUBLIC_GATEWAY_HOST=mc.example.com
NEXT_PUBLIC_GATEWAY_PORT=443
NEXT_PUBLIC_GATEWAY_PROTOCOL=wss
NEXT_PUBLIC_GATEWAY_REVERSE_PROXY=1

# === Data Paths ===
MISSION_CONTROL_DATA_DIR=/var/lib/mission-control/data

# === Data Retention ===
MC_RETAIN_ACTIVITIES_DAYS=90
MC_RETAIN_AUDIT_DAYS=365
MC_RETAIN_LOGS_DAYS=30
```

### 3. Lock Down File Permissions

```bash
chmod 600 .env
chmod 700 .data/
```

---

## Docker Deployment

### Quick Start

```bash
# Build and start with hardened overlay
docker compose -f docker-compose.yml -f docker-compose.hardened.yml up -d
```

### Production Docker Compose

The hardened overlay adds:

- **Read-only filesystem** with tmpfs for `/tmp` and `/app/.next/cache`
- **Capability dropping** — all Linux capabilities dropped, only `NET_BIND_SERVICE` retained
- **No new privileges** — prevents privilege escalation
- **PID limit** — prevents fork bombs (256 max)
- **Memory/CPU limits** — 512MB RAM, 1 CPU
- **Log rotation** — 10MB max, 3 files
- **HSTS, secure cookies** — forced via environment

### Gateway Connectivity

MC inside Docker needs to reach the gateway on the host:

```bash
# Server-side (MC → gateway)
OPENCLAW_GATEWAY_HOST=host.docker.internal

# Browser-side (user browser → gateway)
# Auto-detected for local Docker usage
NEXT_PUBLIC_GATEWAY_HOST=          # Leave empty for auto-detection
NEXT_PUBLIC_GATEWAY_PORT=18789
```

On Linux, the `extra_hosts` entry maps `host.docker.internal` to the host IP.

### Persistent Data

```bash
# Named volume (recommended)
docker volume create mc-data

# Or bind mount
docker run -v /opt/mission-control/data:/app/.data ...
```

### Build with Custom NEXT_PUBLIC_* Variables

`NEXT_PUBLIC_*` variables are baked into the browser bundle at build time:

```bash
NEXT_PUBLIC_GATEWAY_HOST=mc.example.com \
NEXT_PUBLIC_GATEWAY_PORT=443 \
docker compose build
```

### Standalone Mode (No Gateway)

```bash
docker compose --profile standalone up -d
```

Core CRUD features work; live gateway events do not.

### Container Health Checks

The Dockerfile includes a health check:

```bash
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD ["node", "/app/healthcheck.js"]
```

Check status:

```bash
docker inspect --format='{{.State.Health.Status}}' mission-control
```

---

## Manual Deployment

### Standalone Server (Recommended for Bare Metal)

```bash
# 1. Install and build
pnpm install --frozen-lockfile
pnpm build

# 2. Start standalone server
pnpm start:standalone
```

### Full In-Place Update

```bash
# Automated deployment script
BRANCH=main PORT=3000 pnpm deploy:standalone
```

What `deploy:standalone` does:

- Fetches and fast-forwards the specified branch
- Reinstalls dependencies with lockfile
- Rebuilds from clean `.next/`
- Stops old process on target port
- Starts standalone server via `scripts/start-standalone.sh`
- Verifies login page renders and CSS serves correctly

### Using systemd

Create `/etc/systemd/system/mission-control.service`:

```ini
[Unit]
Description=Mission Control Dashboard
After=network.target

[Service]
Type=simple
User=mission-control
Group=mission-control
WorkingDirectory=/opt/mission-control
Environment=NODE_ENV=production
EnvironmentFile=/opt/mission-control/.env
ExecStart=/usr/bin/node .next/standalone/server.js
Restart=on-failure
RestartSec=5
StandardOutput=journal
StandardError=journal

# Security hardening
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=/opt/mission-control/.data
PrivateTmp=yes

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now mission-control
sudo systemctl status mission-control
```

### Using nginx Reverse Proxy

```nginx
server {
    listen 443 ssl http2;
    server_name mc.example.com;

    ssl_certificate /etc/letsencrypt/live/mc.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/mc.example.com/privkey.pem;

    # Security headers
    add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
    add_header X-Frame-Options DENY always;
    add_header X-Content-Type-Options nosniff always;

    # Gateway WebSocket proxy
    location /gateway-ws {
        proxy_pass http://127.0.0.1:18789;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_read_timeout 86400;
    }

    # Mission Control
    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

Then configure:

```bash
NEXT_PUBLIC_GATEWAY_URL=wss://mc.example.com/gateway-ws
```

---

## rg-codebase-engine Integration

### Installation

The rg-codebase-engine skill ships with Mission Control in `skills/rg-codebase-engine/`.

### Requirements

- **ripgrep (rg)** — must be in PATH
- **PowerShell Core 7+** — for `.ps1` scripts
- **Node.js 22+** — for web UI integration

### Install ripgrep

```bash
# Ubuntu/Debian
apt-get install -y ripgrep

# macOS
brew install ripgrep

# Windows
winget install BurntSushi.ripgrep.MSVC
```

### Configure Model Router

Edit `skills/rg-codebase-engine/router-config.json`:

```json
{
  "models": {
    "mimo-v2.5": {
      "role": "high-velocity",
      "max_tokens": 4096,
      "temperature": 0.3
    },
    "deepseek-v4": {
      "role": "deep-reasoning",
      "max_tokens": 8192,
      "temperature": 0.1
    }
  }
}
```

### Usage

```bash
cd skills/rg-codebase-engine

# Literal search (fast)
pwsh ./rg-tool.ps1 search "function" ../../src

# Semantic search
pwsh ./rg-vector-engine.ps1 search "authentication flow" ../../src

# Lint codebase
pwsh ./rg-tool.ps1 lint ../../src

# Route task to optimal model
pwsh ./model-router.ps1 route "security audit"

# Build semantic index
pwsh ./rg-vector-engine.ps1 index ../../src
```

### Create .rgignore

Add to project root:

```
node_modules/
.venv/
dist/
build/
.git/
.next/
.data/
```

### Agent Integration

Agents can invoke rg-codebase-engine tools via Mission Control:

1. **Code Analysis Tasks** — Agents use `rg-tool search` for code navigation
2. **Quality Gates** — Lint results trigger quality reviews
3. **Security Audits** — Semantic search finds security issues
4. **Cost Tracking** — Model routing optimizes token usage

---

## Security Checklist

### Credentials

- [ ] `AUTH_PASS` is 12+ characters, not a dictionary word
- [ ] `API_KEY` is random hex (32+ chars), not the default
- [ ] `AUTH_SECRET` is a unique random string
- [ ] `.env` file permissions are `600`
- [ ] No secrets in version control

### Network

- [ ] `MC_ALLOWED_HOSTS` configured (not `MC_ALLOW_ANY_HOST=1`)
- [ ] Dashboard behind reverse proxy with TLS
- [ ] `MC_ENABLE_HSTS=1` for HTTPS
- [ ] `MC_COOKIE_SECURE=1` for HTTPS
- [ ] `MC_COOKIE_SAMESITE=strict`

### Docker

- [ ] Use hardened overlay: `docker compose -f docker-compose.yml -f docker-compose.hardened.yml up`
- [ ] Container runs as non-root (`nextjs`, UID 1001)
- [ ] Read-only filesystem with tmpfs
- [ ] All capabilities dropped except `NET_BIND_SERVICE`
- [ ] `no-new-privileges` enabled
- [ ] Log rotation configured

### OpenClaw Gateway

- [ ] Gateway bound to localhost (`OPENCLAW_GATEWAY_HOST=127.0.0.1`)
- [ ] Gateway token configured (`OPENCLAW_GATEWAY_TOKEN`)
- [ ] Token NOT exposed via `NEXT_PUBLIC_*` variables

### Monitoring

- [ ] Rate limiting active (`MC_DISABLE_RATE_LIMIT` NOT set)
- [ ] Audit logging enabled
- [ ] Regular backups configured

### Run Security Audit

```bash
bash scripts/security-audit.sh
```

---

## Performance Tuning

### Node.js Optimization

```bash
# Set in .env or systemd
NODE_OPTIONS="--max-old-space-size=1024"
```

### Docker Resource Limits

```yaml
deploy:
  resources:
    limits:
      memory: 1G      # Increase for heavy workloads
      cpus: '2.0'
    reservations:
      memory: 512M
      cpus: '1.0'
```

### SQLite Optimization

Mission Control uses SQLite in WAL mode. For high-throughput:

```bash
# Ensure .data/ is on fast storage (SSD)
# Avoid network-mounted filesystems for SQLite
```

### Next.js Standalone

The standalone build minimizes memory footprint:

```bash
# Build with standalone output (configured in next.config.js)
pnpm build

# Start standalone server
pnpm start:standalone
```

### Cache Configuration

```bash
# Clear Next.js cache
rm -rf .next/cache

# Rebuild
pnpm build
```

### Rate Limiting

Default limits (per minute):

| Endpoint | Limit |
|----------|-------|
| Login | 5 |
| Mutations | 60 |
| Reads | 120 |
| Heavy operations | 10 |
| Agent heartbeat | 30/agent |
| Agent task polling | 20/agent |

Never disable rate limiting in production.

---

## Monitoring Setup

### Health Endpoints

```bash
# Basic health check
curl http://localhost:3000/api/status?action=health

# Full diagnostics (requires API key)
curl -H "x-api-key: $API_KEY" http://localhost:3000/api/diagnostics

# Security audit
curl -H "x-api-key: $API_KEY" http://localhost:3000/api/security-audit?timeframe=day
```

### Docker Health Checks

```bash
# Container status
docker inspect --format='{{.State.Health.Status}}' mission-control

# View health check logs
docker inspect --format='{{json .State.Health}}' mission-control | jq
```

### Log Aggregation

Docker logs are configured with rotation:

```yaml
logging:
  driver: json-file
  options:
    max-size: "10m"
    max-file: "3"
```

View logs:

```bash
# Docker
docker logs -f mission-control

# systemd
journalctl -u mission-control -f
```

### Station Doctor

```bash
bash scripts/station-doctor.sh
```

### Audit Logging

Security events are logged to the audit trail:

- Login attempts (success/failure)
- Task mutations
- User management actions
- Settings changes
- Rate limit hits
- Injection attempts
- Secret exposures

Configure retention:

```bash
MC_RETAIN_AUDIT_DAYS=365
MC_RETAIN_ACTIVITIES_DAYS=90
MC_RETAIN_LOGS_DAYS=30
```

### Security Audit Panel

Access at `/security` in the dashboard for:

- Posture score (0-100)
- Agent trust scores
- MCP call audit
- Timeline visualization

---

## Backup & Recovery

### Automatic Backups

Enable daily automatic backups:

```bash
MC_AUTO_BACKUP=1
```

### Manual Backup

```bash
# SQLite backup
cp .data/mission-control.db .data/backups/mission-control-$(date +%Y%m%d).db

# Full data directory
tar -czf backup-$(date +%Y%m%d).tar.gz .data/
```

### Restore from Backup

```bash
# Stop the service
docker compose down

# Restore database
cp backups/mission-control-20240101.db .data/mission-control.db

# Start the service
docker compose up -d
```

### Docker Volume Backup

```bash
# Backup named volume
docker run --rm -v mc-data:/data -v $(pwd):/backup alpine \
  tar -czf /backup/mc-data-$(date +%Y%m%d).tar.gz -C /data .

# Restore
docker run --rm -v mc-data:/data -v $(pwd):/backup alpine \
  tar -xzf /backup/mc-data-20240101.tar.gz -C /data
```

### Backup Strategy

| Data | Frequency | Retention |
|------|-----------|-----------|
| SQLite DB | Daily | 30 days |
| .env config | On change | Permanent |
| Docker volume | Weekly | 4 weeks |
| Audit logs | Continuous | 365 days |

### Recovery Procedures

**Database corruption:**

```bash
# Check integrity
sqlite3 .data/mission-control.db "PRAGMA integrity_check;"

# Restore from backup
cp backups/mission-control-latest.db .data/mission-control.db
```

**Container won't start:**

```bash
# Check logs
docker logs mission-control --tail 50

# Rebuild image
docker compose build --no-cache
docker compose up -d
```

**Data migration:**

```bash
# Export
sqlite3 .data/mission-control.db .dump > backup.sql

# Import to new location
sqlite3 /new/path/mission-control.db < backup.sql
```

---

## Scaling Strategies

### Single Instance (Current)

Mission Control runs as a single process with SQLite. Sufficient for:

- Up to 50 agents
- Up to 100 concurrent users
- Single-team deployments

### Horizontal Scaling

For larger deployments, consider:

**Option 1: Multiple Instances + Load Balancer**

```nginx
upstream mc_backend {
    server mc-1:3000;
    server mc-2:3000;
}
```

Requires shared storage (NFS/EFS) for `.data/` or external database.

**Option 2: Kubernetes Sidecar**

```yaml
apiVersion: apps/v1
kind: Deployment
spec:
  template:
    spec:
      containers:
      - name: mission-control
        image: mission-control:latest
      - name: gateway
        image: openclaw-gateway:latest
```

### Rate Limiting for Multi-Instance

Current in-memory rate limiter doesn't share state across instances. Options:

1. **Redis** — shared state across instances (Upstash or self-hosted)
2. **SQLite WAL** — leverage existing DB for coordination
3. **Edge KV** — for edge-deployed instances

Implement via `createRateLimiter` factory interface.

### Database Scaling

For high-throughput deployments:

1. **Migrate to PostgreSQL** — for concurrent write-heavy workloads
2. **Read replicas** — for read-heavy monitoring queries
3. **Connection pooling** — PgBouncer for PostgreSQL

### Resource Scaling Guidelines

| Load Level | CPU | RAM | Instances |
|------------|-----|-----|-----------|
| Low (<10 agents) | 1 | 512MB | 1 |
| Medium (10-50) | 2 | 1GB | 1-2 |
| High (50-100) | 4 | 2GB | 2-3 |
| Very High (100+) | 8 | 4GB | 3+ |

### CDN for Static Assets

```nginx
# nginx config for CDN-backed static assets
location /_next/static/ {
    proxy_pass https://cdn.example.com;
    expires 1y;
    add_header Cache-Control "public, immutable";
}
```

---

## Troubleshooting

### Common Issues

**"Internal server error" on login:**

```bash
pnpm rebuild better-sqlite3
```

**Database locked:**

```bash
# Ensure only one instance is running
ps aux | grep server.js

# Check for WAL lock files
ls -la .data/mission-control.db*
```

**Gateway unreachable from Docker:**

```bash
# Test from inside container
docker exec mission-control curl -s http://host.docker.internal:18789

# Verify env vars
docker exec mission-control env | grep -i gateway
```

**WebSocket not connecting:**

```bash
# Check firewall
ufw status

# Test WebSocket
curl -i -N -H "Connection: Upgrade" \
  -H "Upgrade: websocket" \
  -H "Sec-WebSocket-Version: 13" \
  -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
  http://localhost:18789
```

### Getting Help

- **Documentation:** `/docs` directory
- **Security issues:** security@builderz.dev
- **Issues:** GitHub Issues

---

## Appendix A: Environment Variables Reference

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `AUTH_USER` | Yes | `admin` | Admin username |
| `AUTH_PASS` | Yes | - | Admin password (12+ chars) |
| `API_KEY` | Yes | - | API key for headless access |
| `AUTH_SECRET` | Yes | - | Session secret |
| `PORT` | No | `3000` | Server port |
| `MC_ALLOWED_HOSTS` | Yes | `localhost` | Allowed hosts |
| `MC_COOKIE_SECURE` | Yes | - | Set to `1` for HTTPS |
| `MC_COOKIE_SAMESITE` | Yes | `strict` | CSRF protection |
| `MC_ENABLE_HSTS` | Yes | - | Set to `1` for HTTPS |
| `OPENCLAW_GATEWAY_HOST` | Yes | `127.0.0.1` | Gateway host |
| `OPENCLAW_GATEWAY_PORT` | Yes | `18789` | Gateway port |
| `OPENCLAW_GATEWAY_TOKEN` | Yes | - | Gateway auth token |
| `MISSION_CONTROL_DATA_DIR` | No | `.data/` | Data directory |
| `MC_AUTO_BACKUP` | No | - | Enable auto backups |

## Appendix B: rg-codebase-engine Commands

| Tool | Command | Description |
|------|---------|-------------|
| `rg-tool.ps1` | `search` | Literal pattern matching |
| | `symbols` | Find declarations |
| | `fuzzy` | Fuzzy search |
| | `lint` | Anti-pattern detection |
| | `replace` | Safe bulk replacements |
| | `exec` | Execute commands on matches |
| `rg-vector-engine.ps1` | `index` | Build semantic index |
| | `search` | Conceptual search |
| | `validate` | Check chunk coherence |
| | `stats` | Index statistics |
| `model-router.ps1` | `route` | Route task to model |
| | `status` | Router status |
| | `config` | View configuration |
