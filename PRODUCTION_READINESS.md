# Mission Control — Production Readiness Checklist

> Pre-deployment verification for Mission Control v2.0.1

---

## 1. Security

- [ ] **Admin credentials changed** — `AUTH_PASS` is not a known insecure default (`admin`, `password`, `changeme`)
- [ ] **AUTH_PASS_B64 verified** — If using base64-encoded password, decode matches intended password
- [ ] **HTTPS enabled** — `NEXT_PUBLIC_FORCE_HTTPS=1` or reverse proxy terminates TLS
- [ ] **CSP headers active** — Nonce-based Content Security Policy applied
- [ ] **Rate limiting configured** — Login endpoints protected against brute-force
- [ ] **Trusted proxies defined** — `MC_TRUSTED_PROXIES` set if behind reverse proxy
- [ ] **Secrets not in version control** — `.env` excluded from git, no credentials in code
- [ ] **API keys rotated** — Default API keys replaced with unique values
- [ ] **Session cookie security** — HttpOnly, Secure, SameSite flags verified
- [ ] **SQL injection prevention** — All queries use parameterized statements
- [ ] **XSS protection** — CSP `script-src` nonce enforced, React escaping intact

## 2. Database

- [ ] **WAL mode enabled** — SQLite journal mode is WAL for concurrent access
- [ ] **Foreign keys enforced** — `PRAGMA foreign_keys = ON` verified
- [ ] **Busy timeout set** — `PRAGMA busy_timeout = 5000` for contention handling
- [ ] **Migrations applied** — `runMigrations()` runs successfully on startup
- [ ] **Data directory writable** — `.data/` directory has correct permissions
- [ ] **Backup strategy** — Automated backup via `/api/backup` or scheduled `sqlite3 .data/mission-control.db ".backup backup.db"`
- [ ] **Backup restoration tested** — Restore from backup verified to work

## 3. Configuration

- [ ] **Environment variables set** — All required `NEXT_PUBLIC_*` vars configured at build time
- [ ] **PORT configured** — Server listens on correct port (default 3000)
- [ ] **HOST binding** — `0.0.0.0` for container/Docker, `127.0.0.1` for local dev
- [ ] **Data directory path** — `MISSION_CONTROL_DATA_DIR` points to persistent storage
- [ ] **Gateway URL** — `NEXT_PUBLIC_GATEWAY_URL` set if using external gateway
- [ ] **Node version** — Running Node.js ≥22 (verified by `verify:node` script)

## 4. Deployment

- [ ] **Docker image built** — Multi-stage build completes without errors
- [ ] **Volume mounted** — `.data/` directory persisted as Docker volume
- [ ] **Health check passing** — `/health` endpoint returns 200
- [ ] **Logs accessible** — Container logs visible via `docker logs` or log aggregator
- [ ] **Resource limits set** — CPU/memory limits configured in Docker/k8s
- [ ] **Restart policy** — Container restarts on failure (`--restart unless-stopped`)

## 5. Testing

- [ ] **Unit tests pass** — `pnpm test` returns 0
- [ ] **Lint passes** — `pnpm lint` returns 0
- [ ] **Type check passes** — `pnpm typecheck` returns 0
- [ ] **Build succeeds** — `pnpm build` completes without errors
- [ ] **E2E tests pass** — `pnpm test:e2e` returns 0 (if applicable)

## 6. Monitoring & Observability

- [ ] **Health endpoint monitored** — Load balancer or uptime check on `/health`
- [ ] **Structured logging** — Pino JSON logs configured for aggregation
- [ ] **Error tracking** — Errors logged with context for debugging
- [ ] **Audit log enabled** — Security events recorded in `audit_log` table
- [ ] **Activity stream active** — User actions tracked in `activities` table

## 7. Performance

- [ ] **SQLite WAL mode** — Concurrent read performance optimized
- [ ] **Build optimization** — `next build` output is production-ready
- [ ] **Static assets cached** — CDN or reverse proxy caching for static files
- [ ] **Bundle size acceptable** — No unnecessary dependencies bloating the client bundle
- [ ] **Memory usage reasonable** — No memory leaks in long-running processes

## 8. Backup & Recovery

- [ ] **Backup schedule defined** — Regular backups of `.data/mission-control.db`
- [ ] **Backup storage location** — Backups stored off-machine or in cloud storage
- [ ] **Recovery procedure documented** — Steps to restore from backup documented
- [ ] **Recovery tested** — Recovery procedure verified in staging environment

## 9. Network & Access

- [ ] **Firewall configured** — Only necessary ports exposed (3000, or reverse proxy)
- [ ] **Reverse proxy configured** — Nginx/Caddy/Traefik handles TLS termination
- [ ] **CORS configured** — If API accessed from different origins
- [ ] **WebSocket proxy** — Reverse proxy configured for WebSocket upgrade if applicable

## 10. Documentation

- [ ] **Deployment guide** — Steps to deploy documented
- [ ] **Environment reference** — All env vars documented
- [ ] **Troubleshooting guide** — Common issues and solutions documented
- [ ] **API documentation** — OpenAPI spec available at `/docs` endpoint

---

## Quick Deploy Commands

```bash
# Build and start locally
pnpm install && pnpm build && pnpm start

# Docker
docker build -t mission-control .
docker run -d \
  -p 3000:3000 \
  -v mission-control-data:/app/.data \
  -e AUTH_USER=admin \
  -e AUTH_PASS=<strong-password> \
  --restart unless-stopped \
  mission-control

# Verify health
curl http://localhost:3000/health
```

## Environment Variables Reference

| Variable | Required | Default | Description |
|----------|----------|---------|-------------|
| `AUTH_USER` | No | `admin` | Admin username |
| `AUTH_PASS` | No | (none) | Admin password (use /setup if unset) |
| `AUTH_PASS_B64` | No | (none) | Base64-encoded admin password |
| `PORT` | No | `3000` | Server port |
| `MISSION_CONTROL_DATA_DIR` | No | `.data` | Data directory path |
| `NEXT_PUBLIC_GATEWAY_URL` | No | (auto) | Gateway WebSocket URL |
| `NEXT_PUBLIC_FORCE_HTTPS` | No | `0` | Force HTTPS redirect |
| `MC_TRUSTED_PROXIES` | No | (empty) | Trusted proxy IPs |
| `MC_DISABLE_RATE_LIMIT` | No | `0` | Disable rate limiting |

---

*Last updated: 2026-06-18*
