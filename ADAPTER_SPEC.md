# Adapter Specification

## Overview

Mission Control uses a **framework adapter pattern** to provide a unified interface for agents built on different AI frameworks (Claude SDK, CrewAI, LangGraph, AutoGen, OpenClaw, or any custom framework via GenericAdapter). Adapters translate framework-specific agent behavior into a standardized protocol the system understands.

---

## Interface Definition

All adapters implement the `FrameworkAdapter` interface defined in `src/lib/adapters/adapter.ts`:

```typescript
export interface FrameworkAdapter {
  readonly framework: string
  register(agent: AgentRegistration): Promise<void>
  heartbeat(payload: HeartbeatPayload): Promise<void>
  reportTask(report: TaskReport): Promise<void>
  getAssignments(agentId: string): Promise<Assignment[]>
  disconnect(agentId: string): Promise<void>
}
```

---

## Required Types

### AgentRegistration

```typescript
export interface AgentRegistration {
  agentId: string        // Unique agent identifier
  name: string           // Human-readable agent name
  framework: string      // Framework identifier (set by dispatcher, not the agent)
  metadata?: Record<string, unknown>  // Arbitrary key-value pairs (version, runtime, etc.)
}
```

### HeartbeatPayload

```typescript
export interface HeartbeatPayload {
  agentId: string
  status: string         // e.g. 'online', 'busy', 'idle', 'error'
  metrics?: Record<string, unknown>  // e.g. { cpu: 42, tasksInProgress: 1 }
}
```

### TaskReport

```typescript
export interface TaskReport {
  taskId: string
  agentId: string
  progress: number       // 0-100 percentage
  status: string         // e.g. 'in_progress', 'completed', 'failed'
  output?: unknown       // Arbitrary result data
}
```

### Assignment

```typescript
export interface Assignment {
  taskId: string
  description: string
  priority?: number      // 0=critical, 1=high, 2=medium, 3=low
  metadata?: Record<string, unknown>
}
```

---

## Required Methods

| Method | Input | Output | Event Emitted | Purpose |
|--------|-------|--------|---------------|---------|
| `register()` | `AgentRegistration` | `Promise<void>` | `agent.created` | Register a new agent with the system |
| `heartbeat()` | `HeartbeatPayload` | `Promise<void>` | `agent.status_changed` | Update agent status and metrics |
| `reportTask()` | `TaskReport` | `Promise<void>` | `task.updated` | Report progress on an assigned task |
| `getAssignments()` | `agentId: string` | `Promise<Assignment[]>` | *(none)* | Fetch pending task assignments from DB |
| `disconnect()` | `agentId: string` | `Promise<void>` | `agent.status_changed` (offline) | Mark agent as disconnected |

---

## Communication Protocol

Adapters communicate with Mission Control through a **server-side event bus** (`src/lib/event-bus.ts`). All state changes are broadcast as typed events that SSE clients and webhooks consume.

### Event Types Used by Adapters

| Event | When | Payload Shape |
|-------|------|---------------|
| `agent.created` | After `register()` | `{ id, name, framework, status: 'online', ...metadata }` |
| `agent.status_changed` | After `heartbeat()` or `disconnect()` | `{ id, status, metrics?, framework }` |
| `task.updated` | After `reportTask()` | `{ id, agentId, progress, status, output?, framework }` |

### Event Bus Singleton

```typescript
import { eventBus } from '@/lib/event-bus'
eventBus.broadcast(type: EventType, data: any): ServerEvent
```

The bus is a Node.js `EventEmitter` singleton (HMR-safe via `globalThis`). All listeners on `server-event` receive `{ type, data, timestamp }`.

---

## Registration Process

### 1. Adapter Registry (`src/lib/adapters/index.ts`)

Adapters are registered in a static factory map:

```typescript
const adapters: Record<string, () => FrameworkAdapter> = {
  openclaw: () => new OpenClawAdapter(),
  generic: () => new GenericAdapter(),
  crewai: () => new CrewAIAdapter(),
  langgraph: () => new LangGraphAdapter(),
  autogen: () => new AutoGenAdapter(),
  'claude-sdk': () => new ClaudeSdkAdapter(),
}
```

- `getAdapter(framework: string): FrameworkAdapter` — returns a new instance or throws `Unknown framework adapter`.
- `listAdapters(): string[]` — returns all registered framework keys.

### 2. HTTP API (`src/app/api/adapters/route.ts`)

External agents connect via `POST /api/adapters`:

```json
{
  "framework": "crewai",
  "action": "register",
  "payload": {
    "agentId": "crewai-agent-1",
    "name": "Research Agent",
    "metadata": { "version": "2.0" }
  }
}
```

**Actions**: `register`, `heartbeat`, `report`, `assignments`, `disconnect`

**Validation**: `framework` and `action` are required. Each action validates its own required fields (e.g. `register` requires `agentId` + `name`). Role-based auth: `operator` for POST, `viewer` for GET.

### 3. Full Agent Lifecycle

```
register → heartbeat → reportTask → heartbeat → ... → disconnect
    ↓           ↓            ↓
 agent.created  agent.status_changed  task.updated
    ↓           ↓            ↓
    └── SSE listeners receive all events ──┘
```

---

## Task Assignment Query

All adapters delegate `getAssignments()` to `queryPendingAssignments()` in `src/lib/adapters/adapter.ts`, which queries the SQLite `tasks` table:

- Tasks with `status IN ('assigned', 'inbox')` and `assigned_to = agentId OR IS NULL`
- Ordered by priority (critical > high > medium > low), then due date, then creation time
- Limited to 5 results per query

---

## Configuration

Adapters are **stateless**. Configuration is handled at two levels:

1. **Framework key** — The `framework` string used in API calls must match a registered adapter key.
2. **Metadata passthrough** — Arbitrary config can be passed via `AgentRegistration.metadata` and is spread into the `agent.created` event payload.

No environment variables or config files are consumed by adapters directly.

---

## GenericAdapter

The `GenericAdapter` is a special case that accepts **any framework name** in the registration payload:

```typescript
// In GenericAdapter.register():
framework: agent.framework || this.framework
```

This allows agents from unregistered frameworks to connect by specifying their own framework name. The adapter falls back to `'generic'` if no framework is provided.

---

## Adding a New Adapter

1. Create `src/lib/adapters/my-framework.ts`
2. Implement `FrameworkAdapter` with `readonly framework = 'my-framework'`
3. Import and register in `src/lib/adapters/index.ts`:

```typescript
import { MyFrameworkAdapter } from './my-framework'

const adapters = {
  // ...existing...
  'my-framework': () => new MyFrameworkAdapter(),
}
```

4. All adapter compliance tests will automatically include the new adapter (they iterate `listAdapters()`).

---

## Example Adapter Implementation

```typescript
import { eventBus } from '@/lib/event-bus'
import { queryPendingAssignments } from './adapter'
import type {
  FrameworkAdapter,
  AgentRegistration,
  HeartbeatPayload,
  TaskReport,
  Assignment,
} from './adapter'

export class MyFrameworkAdapter implements FrameworkAdapter {
  readonly framework = 'my-framework'

  async register(agent: AgentRegistration): Promise<void> {
    eventBus.broadcast('agent.created', {
      id: agent.agentId,
      name: agent.name,
      framework: this.framework,
      status: 'online',
      ...(agent.metadata ?? {}),
    })
  }

  async heartbeat(payload: HeartbeatPayload): Promise<void> {
    eventBus.broadcast('agent.status_changed', {
      id: payload.agentId,
      status: payload.status,
      metrics: payload.metrics ?? {},
      framework: this.framework,
    })
  }

  async reportTask(report: TaskReport): Promise<void> {
    eventBus.broadcast('task.updated', {
      id: report.taskId,
      agentId: report.agentId,
      progress: report.progress,
      status: report.status,
      output: report.output,
      framework: this.framework,
    })
  }

  async getAssignments(agentId: string): Promise<Assignment[]> {
    return queryPendingAssignments(agentId)
  }

  async disconnect(agentId: string): Promise<void> {
    eventBus.broadcast('agent.status_changed', {
      id: agentId,
      status: 'offline',
      framework: this.framework,
    })
  }
}
```

---

## Compliance Test Requirements

All adapters must pass the compliance suite in `src/lib/adapters/__tests__/adapter-compliance.test.ts`:

1. **Interface compliance** — All 5 methods exist and are callable
2. **Event emission** — Correct event types (`agent.created`, `agent.status_changed`, `task.updated`) with proper payload shapes
3. **Assignment retrieval** — Delegates to `queryPendingAssignments` correctly
4. **Framework identity** — All emitted events include the adapter's `framework` tag
5. **Cross-adapter consistency** — All adapters emit the same event sequence for the same lifecycle actions
6. **Error resilience** — Handles missing optional fields (no metadata, no metrics, no output)

---

## File Structure

```
src/lib/adapters/
├── adapter.ts           # Interface + types + queryPendingAssignments()
├── index.ts             # Registry (getAdapter, listAdapters)
├── claude-sdk.ts        # ClaudeSdkAdapter
├── crewai.ts            # CrewAIAdapter
├── langgraph.ts         # LangGraphAdapter
├── autogen.ts           # AutoGenAdapter
├── openclaw.ts          # OpenClawAdapter
├── generic.ts           # GenericAdapter (accepts any framework name)
└── __tests__/
    ├── adapter-api.test.ts         # API dispatch integration tests
    └── adapter-compliance.test.ts  # Full compliance suite for all adapters
```
