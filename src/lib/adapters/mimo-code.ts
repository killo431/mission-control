import type {
  FrameworkAdapter,
  AgentRegistration,
  HeartbeatPayload,
  TaskReport,
  Assignment,
} from "./adapter"
import { queryPendingAssignments } from "./adapter"
import { eventBus } from "../event-bus"
import { logger } from "../logger"

interface ReconnectionConfig {
  maxRetries: number
  baseDelayMs: number
  maxDelayMs: number
}

interface AgentState {
  agentId: string
  name: string
  framework: string
  metadata?: Record<string, unknown>
  lastHeartbeat: number
  disconnectedAt?: number
  reconnectAttempts: number
  pendingTasks: string[]
}

const DEFAULT_RECONNECT_CONFIG: ReconnectionConfig = {
  maxRetries: 5,
  baseDelayMs: 1000,
  maxDelayMs: 30_000,
}

/**
 * MiMo-Code Framework Adapter
 *
 * Integrates MiMo-Code (AI coding assistant) with Mission Control.
 * Uses @mimo-ai/sdk for programmatic control of MiMo-Code sessions.
 *
 * MiMo-Code provides:
 * - Session management (create, fork, abort, share)
 * - Multi-provider model support (20+ providers)
 * - Agent system (build, plan, general, explore)
 * - MCP server support
 * - PTY/terminal integration
 *
 * Integration flow:
 * 1. MiMo-Code agent registers via POST /api/adapters
 * 2. Adapter broadcasts agent.created event
 * 3. Agent sends heartbeats with status
 * 4. Mission Control assigns tasks via getAssignments()
 * 5. Agent reports task progress
 * 6. Agent disconnects when done
 */
export class MimoCodeAdapter implements FrameworkAdapter {
  readonly framework = "mimo-code"

  private agents = new Map<string, AgentRegistration>()
  private agentStates = new Map<string, AgentState>()
  private reconnectTimers = new Map<string, ReturnType<typeof setTimeout>>()
  private reconnectConfig: ReconnectionConfig

  constructor(config?: Partial<ReconnectionConfig>) {
    this.reconnectConfig = { ...DEFAULT_RECONNECT_CONFIG, ...config }
  }

  async register(agent: AgentRegistration): Promise<void> {
    const existing = this.agents.get(agent.agentId)
    if (existing) {
      logger.info({ agentId: agent.agentId }, "Re-registering previously connected agent")
    }

    this.agents.set(agent.agentId, agent)

    const now = Date.now()
    const existingState = this.agentStates.get(agent.agentId)

    const state: AgentState = {
      agentId: agent.agentId,
      name: agent.name,
      framework: this.framework,
      metadata: agent.metadata,
      lastHeartbeat: now,
      reconnectAttempts: existingState?.reconnectAttempts ?? 0,
      pendingTasks: existingState?.pendingTasks ?? [],
    }
    this.agentStates.set(agent.agentId, state)

    const isReconnect = existing && existingState?.disconnectedAt !== undefined
    if (isReconnect) {
      logger.info(
        { agentId: agent.agentId, name: agent.name, pendingTasks: state.pendingTasks.length },
        "Agent reconnected — recovering state",
      )
      eventBus.broadcast("agent.reconnected", {
        id: agent.agentId,
        name: agent.name,
        status: "online",
        framework: this.framework,
        pendingTasks: state.pendingTasks,
        previousDisconnect: existingState!.disconnectedAt,
      })

      for (const taskId of state.pendingTasks) {
        eventBus.broadcast("task.reassigned", {
          taskId,
          agentId: agent.agentId,
          name: agent.name,
          reason: "agent_reconnected",
        })
      }
    } else {
      eventBus.broadcast("agent.created", {
        id: agent.agentId,
        name: agent.name,
        status: "online",
        framework: this.framework,
        ...agent.metadata,
        provider: "mimo-code",
        capabilities: [
          "session-management",
          "multi-provider-models",
          "agent-system",
          "mcp-servers",
          "pty-terminal",
        ],
      })
    }

    logger.info({ agentId: agent.agentId, name: agent.name, isReconnect }, "Agent registered")
  }

  async heartbeat(payload: HeartbeatPayload): Promise<void> {
    const state = this.agentStates.get(payload.agentId)
    if (state) {
      state.lastHeartbeat = Date.now()
      state.reconnectAttempts = 0
    }

    eventBus.broadcast("agent.status_changed", {
      id: payload.agentId,
      status: payload.status,
      metrics: payload.metrics,
      framework: this.framework,
    })
  }

  async reportTask(report: TaskReport): Promise<void> {
    const state = this.agentStates.get(report.agentId)
    if (state && (report.status === 'completed' || report.status === 'failed')) {
      state.pendingTasks = state.pendingTasks.filter(t => t !== report.taskId)
    } else if (state && report.status === 'in_progress') {
      if (!state.pendingTasks.includes(report.taskId)) {
        state.pendingTasks.push(report.taskId)
      }
    }

    eventBus.broadcast("task.updated", {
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
    const agent = this.agents.get(agentId)
    const state = this.agentStates.get(agentId)

    if (state) {
      state.disconnectedAt = Date.now()
    }

    eventBus.broadcast("agent.status_changed", {
      id: agentId,
      status: "offline",
      framework: this.framework,
    })

    if (state && state.pendingTasks.length > 0) {
      logger.info(
        { agentId, pendingTasks: state.pendingTasks.length },
        "Agent disconnected with pending tasks — scheduling reconnection",
      )
      this.scheduleReconnection(agentId)
    } else {
      this.agents.delete(agentId)
      this.agentStates.delete(agentId)
      logger.info({ agentId }, "Agent disconnected (no pending tasks)")
    }
  }

  private scheduleReconnection(agentId: string): void {
    if (this.reconnectTimers.has(agentId)) return

    const state = this.agentStates.get(agentId)
    if (!state) return

    const attempt = state.reconnectAttempts
    if (attempt >= this.reconnectConfig.maxRetries) {
      logger.warn(
        { agentId, attempts: attempt },
        "Max reconnection attempts reached — giving up",
      )
      eventBus.broadcast("agent.reconnect_failed", {
        agentId,
        name: state.name,
        attempts: attempt,
        pendingTasks: state.pendingTasks,
      })

      for (const taskId of state.pendingTasks) {
        eventBus.broadcast("task.escalated", {
          id: taskId,
          title: `Task pending from disconnected agent ${state.name}`,
          reason: "agent_disconnected_no_reconnect",
          workspace_id: 1,
        })
      }

      this.agents.delete(agentId)
      this.agentStates.delete(agentId)
      return
    }

    const delay = Math.min(
      this.reconnectConfig.baseDelayMs * Math.pow(2, attempt),
      this.reconnectConfig.maxDelayMs,
    )

    logger.info({ agentId, attempt: attempt + 1, delayMs: delay }, "Scheduling reconnection attempt")

    const timer = setTimeout(() => {
      this.reconnectTimers.delete(agentId)
      const currentState = this.agentStates.get(agentId)
      if (currentState) {
        currentState.reconnectAttempts = attempt + 1
      }
    }, delay)

    this.reconnectTimers.set(agentId, timer)
  }

  getRegisteredAgents(): AgentRegistration[] {
    return Array.from(this.agents.values())
  }

  isRegistered(agentId: string): boolean {
    return this.agents.has(agentId)
  }

  getAgentState(agentId: string): AgentState | undefined {
    return this.agentStates.get(agentId)
  }

  recoverState(agentId: string): { agent: AgentRegistration | undefined; state: AgentState | undefined } {
    return {
      agent: this.agents.get(agentId),
      state: this.agentStates.get(agentId),
    }
  }

  destroy(): void {
    for (const timer of this.reconnectTimers.values()) {
      clearTimeout(timer)
    }
    this.reconnectTimers.clear()
    this.agents.clear()
    this.agentStates.clear()
  }
}
