# Mission Control — Architecture Blueprint

> OpenClaw Mission Control v2.0.1 — Open-source AI agent orchestration dashboard

---

## 1. Technology Stack

| Layer | Technology | Version | Purpose |
|-------|-----------|---------|---------|
| **Runtime** | Node.js | ≥22 | Server runtime |
| **Framework** | Next.js | 16.1.6 | Full-stack React framework (App Router) |
| **Language** | TypeScript | 5.7.2 | Type-safe development |
| **UI Library** | React | 19.0.1 | Component rendering |
| **Styling** | Tailwind CSS | 3.4.17 | Utility-first CSS |
| **State** | Zustand | 5.0.11 | Client-side state management |
| **Database** | SQLite (better-sqlite3) | 12.6.2 | Embedded relational DB |
| **Realtime** | WebSocket (ws) | 8.19.0 | Gateway connection |
| **Realtime** | Server-Sent Events | — | Local DB event streaming |
| **Terminal** | xterm.js + node-pty | 6.0.0 / 1.1.0 | Embedded terminal sessions |
| **Charts** | Recharts | 3.7.0 | Data visualization |
| **Graphs** | Reagraph | 4.30.8 | Memory graph visualization |
| **Validation** | Zod | 4.3.6 | Runtime schema validation |
| **i18n** | next-intl | 4.8.3 | Internationalization |
| **Theming** | next-themes | 0.4.6 | Dark/light theme switching |
| **Logging** | Pino | 10.3.1 | Structured JSON logging |
| **Testing** | Vitest + Playwright | 2.1.5 / 1.51.0 | Unit + E2E testing |
| **Package Mgr** | pnpm | 10.29.3 | Dependency management |

---

## 2. Architecture Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                        CLIENT (Browser)                         │
│                                                                 │
│  ┌─────────────┐  ┌──────────────┐  ┌───────────────────────┐  │
│  │  Next.js    │  │   Zustand    │  │   WebSocket Client    │  │
│  │  App Router │  │   Store      │  │   (Gateway Connect)   │  │
│  │  (RSC+CSR)  │  │              │  │                       │  │
│  └──────┬──────┘  └──────┬───────┘  └───────────┬───────────┘  │
│         │                │                       │              │
│  ┌──────┴────────────────┴───────────────────────┴───────────┐  │
│  │                    React Component Tree                    │  │
│  │  NavRail │ HeaderBar │ Panel Content │ LiveFeed │ ChatPanel │  │
│  └─────────────────────────────┬─────────────────────────────┘  │
└────────────────────────────────┼────────────────────────────────┘
                                 │
                    ┌────────────┴────────────┐
                    │    HTTP / SSE / WS       │
                    └────────────┬────────────┘
                                 │
┌────────────────────────────────┼────────────────────────────────┐
│                     NEXT.JS SERVER                              │
│                                                                 │
│  ┌─────────────────────────────────────────────────────────┐    │
│  │                  API Route Handlers                      │    │
│  │  /api/auth/*  /api/tasks/*  /api/agents/*  /api/chat/*  │    │
│  │  /api/sessions/*  /api/memory/*  /api/skills/*  ...     │    │
│  │  (65 route groups, REST-style)                           │    │
│  └─────────────────────────────┬───────────────────────────┘    │
│                                │                                │
│  ┌─────────────────────────────┴───────────────────────────┐    │
│  │                  Service Layer (lib/)                    │    │
│  │  auth.ts │ db.ts │ webhooks.ts │ scheduler.ts │ ...     │    │
│  └─────────────────────────────┬───────────────────────────┘    │
│                                │                                │
│  ┌─────────────────────────────┴───────────────────────────┐    │
│  │                  SQLite Database                         │    │
│  │  mission-control.db (WAL mode, foreign keys ON)          │    │
│  └─────────────────────────────────────────────────────────┘    │
│                                                                 │
│  ┌─────────────────────────────────────────────────────────┐    │
│  │              External Gateway (WebSocket)                │    │
│  │  OpenClaw Gateway ←→ Mission Control                     │    │
│  └─────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────────┘
```

### Architecture Pattern: **Monolithic SPA with API Routes**

- **Next.js App Router** handles both SSR (layout/metadata) and client-side SPA behavior
- **Single catch-all route** (`[[...panel]]/page.tsx`) acts as a client-side router via Zustand `activeTab`
- **65 API route groups** provide REST endpoints for all backend operations
- **SQLite** is the sole data store — zero external database dependencies
- **WebSocket** connects to external OpenClaw Gateway for agent orchestration
- **SSE** streams local database changes to the client in real-time

---

## 3. Component Architecture

```
src/
├── app/
│   ├── layout.tsx              # Root layout (ThemeProvider, i18n, fonts)
│   ├── [[...panel]]/page.tsx   # SPA shell — boots app, routes panels
│   ├── api/                    # 65 REST API route groups
│   │   ├── auth/               # Authentication (login, me, sessions)
│   │   ├── tasks/              # Task CRUD, assignments
│   │   ├── agents/             # Agent registry, status
│   │   ├── chat/               # Inter-agent messaging
│   │   ├── sessions/           # Claude/Codex/Hermes sessions
│   │   ├── memory/             # Memory browser, graph
│   │   ├── skills/             # Skill registry
│   │   ├── cron/               # Scheduled jobs
│   │   ├── webhooks/           # Outbound webhooks
│   │   └── ...                 # 55+ more route groups
│   ├── login/                  # Login page
│   ├── setup/                  # First-time setup wizard
│   ├── health/                 # Health check endpoint
│   └── docs/                   # API documentation
├── components/
│   ├── layout/                 # App shell (NavRail, HeaderBar, LiveFeed)
│   ├── panels/                 # 30+ feature panels (tasks, agents, logs, etc.)
│   ├── dashboard/              # Dashboard widgets
│   ├── chat/                   # Agent-to-agent chat
│   ├── terminal/               # xterm.js terminal emulator
│   ├── modals/                 # Global modals (ProjectManager, ExecApproval)
│   ├── onboarding/             # First-run wizard
│   ├── settings/               # Settings panels
│   └── ui/                     # Shared primitives (Button, Loader, etc.)
├── lib/
│   ├── db.ts                   # SQLite connection + helpers
│   ├── auth.ts                 # Session auth, API key auth, RBAC
│   ├── websocket.ts            # Gateway WebSocket client
│   ├── api-client.ts           # Client-side fetch wrapper (401 handling)
│   ├── rate-limit.ts           # In-memory rate limiting
│   ├── csp.ts                  # Content Security Policy builder
│   ├── event-bus.ts            # Server-side event broadcasting
│   ├── scheduler.ts            # Cron job scheduler
│   ├── webhooks.ts             # Outbound webhook system
│   └── ...                     # 100+ utility modules
├── store/
│   └── index.ts                # Zustand store (1192 lines, single store)
├── types/                      # Shared TypeScript types
└── i18n/                       # Internationalization messages
```

### Panel Routing System

The app uses a **client-side panel router** — `ContentRouter` in `page.tsx` maps `activeTab` to panel components:

| Panel | Component | Purpose |
|-------|-----------|---------|
| `overview` | Dashboard | Main dashboard with widgets |
| `tasks` | TaskBoardPanel | Kanban-style task board |
| `agents` | AgentSquadPanelPhase3 | Agent registry + management |
| `chat` | ChatPagePanel | Agent-to-agent communication |
| `logs` | LogViewerPanel | Real-time log viewer |
| `cron` | CronManagementPanel | Scheduled job management |
| `memory` | MemoryBrowserPanel | Memory file browser + graph |
| `tokens` | CostTrackerPanel | Token usage + cost tracking |
| `settings` | SettingsPanel | Application settings |
| `security` | SecurityAuditPanel | Security posture dashboard |
| `debug` | DebugPanel | Debug information |
| ... | ... | 30+ panels total |

---

## 4. Data Flow Patterns

### 4.1 Client → Server (HTTP API)

```
Component → apiFetch() → /api/* → Next.js Route Handler → SQLite → JSON Response
```

- `apiFetch()` wraps `fetch()` with credential inclusion, 401 redirect, error normalization
- All API routes use `NextRequest`/`NextResponse` from Next.js
- JSON request/response format throughout

### 4.2 Server → Client (SSE)

```
SQLite Change → eventBus.broadcast() → SSE Handler → Client EventSource → Zustand Store
```

- `eventBus` broadcasts events when data changes
- SSE endpoint streams events to connected clients
- `useServerEvents()` hook processes events and updates Zustand store

### 4.3 Gateway Communication (WebSocket)

```
OpenClaw Gateway ←→ WebSocket Client → Zustand Store → React Components
```

- Bidirectional WebSocket for real-time agent orchestration
- Supports session updates, logs, spawn results, cron status
- Auto-reconnection with exponential backoff
- Device identity authentication

### 4.4 Real-time Chat Flow

```
Agent A → Gateway WS → MC Server → SQLite → SSE → Client Store → ChatPanel
```

- Messages persist to SQLite, broadcast via SSE
- Optimistic UI updates for sent messages
- Deduplication by message ID

---

## 5. State Management

### Zustand Store (`src/store/index.ts`)

**Single monolithic store** with `subscribeWithSelector` middleware. Key state domains:

| Domain | State | Persistence |
|--------|-------|-------------|
| **Auth** | `currentUser`, `activeTenant`, `activeProject` | localStorage |
| **Sessions** | `sessions`, `selectedSession` | In-memory |
| **Tasks** | `tasks`, `selectedTask` | In-memory (synced via SSE) |
| **Agents** | `agents`, `selectedAgent` | In-memory (synced via SSE) |
| **Chat** | `chatMessages`, `conversations` | In-memory |
| **Logs** | `logs`, `logFilters` | In-memory (capped at 1000) |
| **UI** | `activeTab`, `sidebarExpanded`, `liveFeedOpen` | localStorage |
| **Memory** | `memoryFiles`, `memoryContent` | In-memory |
| **Skills** | `skillsList`, `skillGroups` | In-memory |
| **Config** | `dashboardMode`, `interfaceMode`, `subscription` | localStorage |

### Local Storage Keys

| Key | Purpose |
|-----|---------|
| `mc-active-tenant` | Selected tenant/organization |
| `mc-active-project` | Selected project |
| `mc-sidebar-expanded` | Sidebar state |
| `mc-sidebar-groups` | Collapsed nav groups |
| `mc-livefeed-open` | Live feed panel state |
| `mc-header-density` | Header mode (focus/compact) |
| `mc-dashboard-layout` | Dashboard widget order |
| `mc-update-dismissed-version` | Dismissed update version |

---

## 6. Database Schema

SQLite with WAL mode, foreign keys enabled, busy_timeout=5000ms.

### Core Tables

| Table | Purpose |
|-------|---------|
| `users` | User accounts (admin, operator, viewer) |
| `user_sessions` | Active sessions with token auth |
| `tasks` | Task board items with status/priority |
| `agents` | Agent registry with status tracking |
| `activities` | Audit/activity stream |
| `notifications` | User notifications |
| `messages` | Inter-agent chat messages |
| `comments` | Task comments with @mentions |
| `task_subscriptions` | Agent-task subscriptions |
| `cron_jobs` | Scheduled task definitions |
| `audit_log` | Security audit trail |
| `tenants` | Multi-tenant organization data |
| `workspaces` | Workspace scoping |
| `provision_jobs` | Tenant provisioning jobs |
| `provision_events` | Provisioning event log |
| `token_usage` | API token consumption tracking |
| `settings` | Key-value configuration |
| `security_events` | Security event log |
| `webhooks` | Outbound webhook definitions |
| `alert_rules` | Alert rule definitions |

### Migrations

- Managed via `src/lib/migrations.ts`
- Versioned schema updates applied on startup
- Safe to run multiple times (idempotent)

---

## 7. API Structure

### Route Groups (65 total)

```
/api/auth/          — Login, logout, session, password change
/api/tasks/         — CRUD, assignments, status transitions
/api/agents/        — Registry, status, soul content
/api/chat/          — Messages, conversations
/api/sessions/      — Claude/Codex/Hermes session management
/api/memory/        — Memory browser, graph, search
/api/skills/        — Skill registry, groups
/api/cron/          — Scheduled job CRUD
/api/webhooks/      — Outbound webhook management
/api/alerts/        — Alert rule management
/api/tokens/        — Token usage tracking
/api/activities/    — Activity feed
/api/notifications/ — Notification management
/api/audit/         — Audit trail
/api/projects/      — Project management
/api/gateways/      — Gateway configuration
/api/security-scan/ — Security scanning
/api/exec-approvals/ — Execution approval workflow
/api/spawn/         — Agent spawning
/api/status/        — Health, capabilities
/api/super/         — Super admin operations
/api/setup/         — First-time setup
```

### Authentication Methods

1. **Session Cookie** — Web UI (MC_SESSION cookie, HttpOnly)
2. **API Key** — Programmatic access (X-API-Key header)
3. **Proxy Auth** — Trusted proxy header (X-Forwarded-For)
4. **Device Identity** — WebSocket authentication (signed payloads)

### Response Format

```json
{
  "data": { ... },
  "error": null
}
```

---

## 8. Security Patterns

### Authentication & Authorization

- **RBAC**: admin, operator, viewer roles
- **Session tokens**: Cryptographically random, stored in HttpOnly cookies
- **API keys**: SHA-256 hashed, per-user
- **Timing-safe comparison**: Prevents timing attacks on token validation
- **Auto-seeded admin**: From `AUTH_PASS` / `AUTH_PASS_B64` env vars

### Content Security Policy

- Nonce-based CSP for script execution
- `strict-dynamic` for script loading
- `frame-ancestors 'none'` (clickjacking protection)
- `object-src 'none'`

### Rate Limiting

- In-memory sliding window rate limiter
- Configurable per-route limits
- Trusted proxy IP support
- Graceful bypass with `MC_DISABLE_RATE_LIMIT`

### Input Validation

- Zod schemas for API input validation
- SQL injection prevention via parameterized queries
- XSS protection via React's automatic escaping + CSP

### Security Events

- Login failures, password changes, user creation/deletion logged
- Audit trail for admin operations
- Security scan endpoint for vulnerability detection

### Secret Management

- `.env` file for local development
- Docker build args for production
- `.gitignore` excludes sensitive files
- Secret scanner in `src/lib/secret-scanner.ts`

---

## 9. Deployment

### Docker

```bash
# Multi-stage build
docker build -t mission-control .
docker run -p 3000:3000 -v ./.data:/app/.data mission-control
```

### Environment Variables

| Variable | Purpose | Default |
|----------|---------|---------|
| `AUTH_USER` | Admin username | `admin` |
| `AUTH_PASS` | Admin password | (none — use /setup) |
| `PORT` | Server port | `3000` |
| `MISSION_CONTROL_DATA_DIR` | Data directory | `.data` |
| `NEXT_PUBLIC_GATEWAY_URL` | Gateway WebSocket URL | (auto-detect) |
| `NEXT_PUBLIC_FORCE_HTTPS` | Force HTTPS redirect | `0` |

### Production Considerations

- **SQLite WAL mode**: Enables concurrent reads during writes
- **Data directory**: Mount as a volume for persistence
- **Backups**: Built-in backup endpoint at `/api/backup`
- **Health check**: `/health` endpoint for load balancers
- **Standalone mode**: `pnpm start:standalone` for minimal deployments

### Scaling

- **Single-instance**: SQLite is file-based; single-writer constraint
- **Read replicas**: Not natively supported (would need external DB)
- **Horizontal scaling**: Not applicable (stateful SQLite)
- **Recommended**: Single instance with sufficient resources

---

## 10. Key Design Decisions

1. **Monolithic SPA**: Single page with client-side routing reduces complexity; no need for complex SSR hydration
2. **SQLite**: Zero-dependency database; perfect for self-hosted single-instance deployment
3. **Zustand**: Lightweight, no boilerplate; single store keeps state predictable
4. **SSE + WebSocket**: Dual realtime approach — SSE for local DB changes, WebSocket for gateway communication
5. **Panel System**: Lazy-loaded panels keep initial bundle small; 30+ panels load on demand
6. **Local Mode**: Can operate without gateway connection; graceful degradation
7. **Plugin Architecture**: `getPluginPanel()` allows extensibility without modifying core

---

## Appendix: File Counts

| Directory | Files | Purpose |
|-----------|-------|---------|
| `src/app/api/` | 65 route groups | REST API endpoints |
| `src/components/panels/` | 30+ panels | Feature UI panels |
| `src/lib/` | 116 modules | Business logic, utilities |
| `src/store/` | 1 file (1192 lines) | Global state |
| `tests/` | Vitest + Playwright | Unit + E2E tests |
