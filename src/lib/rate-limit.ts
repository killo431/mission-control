import { NextResponse } from 'next/server'
import { extractClientIpFromTrusted } from './request'
import { logSecurityEvent } from './security-events'
import { getDatabase } from './db'

interface RateLimitEntry {
  count: number
  resetAt: number
}

interface RateLimiterOptions {
  windowMs: number
  maxRequests: number
  message?: string
  /** If true, MC_DISABLE_RATE_LIMIT will not bypass this limiter */
  critical?: boolean
  /** Max entries in the backing map before evicting oldest (default: 10_000) */
  maxEntries?: number
}

const DEFAULT_MAX_ENTRIES = 10_000

let rateLimitTableCreated = false

function ensureRateLimitTable(): void {
  if (rateLimitTableCreated) return
  try {
    const db = getDatabase()
    db.exec(`
      CREATE TABLE IF NOT EXISTS rate_limit_counters (
        key TEXT NOT NULL,
        limiter_id TEXT NOT NULL,
        count INTEGER NOT NULL DEFAULT 1,
        reset_at INTEGER NOT NULL,
        PRIMARY KEY (key, limiter_id)
      );
      CREATE INDEX IF NOT EXISTS idx_rate_limit_reset ON rate_limit_counters(reset_at);
    `)
    rateLimitTableCreated = true
  } catch {
    // DB not ready yet — will retry on next call
  }
}

function persistRateLimitEntry(key: string, limiterId: string, count: number, resetAt: number): void {
  try {
    const db = getDatabase()
    db.prepare(`
      INSERT INTO rate_limit_counters (key, limiter_id, count, reset_at)
      VALUES (?, ?, ?, ?)
      ON CONFLICT(key, limiter_id) DO UPDATE SET count = ?, reset_at = ?
    `).run(key, limiterId, count, resetAt, count, resetAt)
  } catch {
    // non-fatal — in-memory fallback is already active
  }
}

function loadRateLimitEntry(key: string, limiterId: string): RateLimitEntry | null {
  try {
    const db = getDatabase()
    const row = db.prepare(`
      SELECT count, reset_at FROM rate_limit_counters
      WHERE key = ? AND limiter_id = ?
    `).get(key, limiterId) as { count: number; reset_at: number } | undefined
    if (!row) return null
    return { count: row.count, resetAt: row.reset_at }
  } catch {
    return null
  }
}

function deleteRateLimitEntry(key: string, limiterId: string): void {
  try {
    const db = getDatabase()
    db.prepare('DELETE FROM rate_limit_counters WHERE key = ? AND limiter_id = ?').run(key, limiterId)
  } catch {
    // non-fatal
  }
}

function cleanupExpiredEntries(): void {
  try {
    const db = getDatabase()
    db.prepare('DELETE FROM rate_limit_counters WHERE reset_at < ?').run(Date.now())
  } catch {
    // non-fatal
  }
}

/** Evict the entry with the earliest resetAt when at capacity */
function evictOldest(store: Map<string, RateLimitEntry>) {
  let oldestKey: string | null = null
  let oldestReset = Infinity
  for (const [key, entry] of store) {
    if (entry.resetAt < oldestReset) {
      oldestReset = entry.resetAt
      oldestKey = key
    }
  }
  if (oldestKey) store.delete(oldestKey)
}

// Trusted proxy IPs (comma-separated). Only parse XFF when behind known proxies.
const TRUSTED_PROXIES = new Set(
  (process.env.MC_TRUSTED_PROXIES || '').split(',').map(s => s.trim()).filter(Boolean)
)

// Re-export for external consumers
export { extractClientIpFromTrusted } from './request'

/**
 * Extract client IP using the global MC_TRUSTED_PROXIES set.
 */
export function extractClientIp(request: Request): string {
  return extractClientIpFromTrusted(request, TRUSTED_PROXIES)
}

let _limiterSeq = 0

export function createRateLimiter(options: RateLimiterOptions) {
  const store = new Map<string, RateLimitEntry>()
  const maxEntries = options.maxEntries ?? DEFAULT_MAX_ENTRIES
  const limiterId = `ip_${++_limiterSeq}`

  ensureRateLimitTable()

  // Periodic cleanup every 60s — both in-memory and DB
  const cleanupInterval = setInterval(() => {
    const now = Date.now()
    for (const [key, entry] of store) {
      if (now > entry.resetAt) store.delete(key)
    }
    cleanupExpiredEntries()
  }, 60_000)
  if (cleanupInterval.unref) cleanupInterval.unref()

  return function checkRateLimit(request: Request): NextResponse | null {
    if (process.env.MC_DISABLE_RATE_LIMIT === '1' && !options.critical && (process.env.NODE_ENV !== 'production' || process.env.MISSION_CONTROL_TEST_MODE === '1')) return null
    const ip = extractClientIp(request)
    const now = Date.now()
    const entry = store.get(ip)

    if (!entry || now > entry.resetAt) {
      if (!entry && store.size >= maxEntries) evictOldest(store)
      const newEntry = { count: 1, resetAt: now + options.windowMs }
      store.set(ip, newEntry)
      persistRateLimitEntry(ip, limiterId, 1, newEntry.resetAt)
      return null
    }

    entry.count++
    persistRateLimitEntry(ip, limiterId, entry.count, entry.resetAt)
    if (entry.count > options.maxRequests) {
      try { logSecurityEvent({ event_type: 'rate_limit_hit', severity: 'warning', source: 'rate-limiter', detail: JSON.stringify({ ip }), ip_address: ip, workspace_id: 1, tenant_id: 1 }) } catch {}
      return NextResponse.json(
        { error: options.message || 'Too many requests. Please try again later.' },
        { status: 429 }
      )
    }

    return null
  }
}

export const loginLimiter = createRateLimiter({
  windowMs: 60_000,
  maxRequests: 5,
  message: 'Too many login attempts. Try again in a minute.',
  critical: true,
})

export const mutationLimiter = createRateLimiter({
  windowMs: 60_000,
  maxRequests: 60,
})

export const readLimiter = createRateLimiter({
  windowMs: 60_000,
  maxRequests: 120,
})

export const heavyLimiter = createRateLimiter({
  windowMs: 60_000,
  maxRequests: 10,
  message: 'Too many requests for this resource. Please try again later.',
})

// ---------------------------------------------------------------------------
// Per-agent rate limiter
// ---------------------------------------------------------------------------

/**
 * Rate limit by agent identity (x-agent-name header) instead of IP.
 * Useful for agent-facing endpoints where multiple agents share an IP
 * (e.g. all running on the same server) but each should have its own quota.
 *
 * Falls back to IP-based limiting if no agent name is provided.
 */
export function createAgentRateLimiter(options: RateLimiterOptions) {
  const store = new Map<string, RateLimitEntry>()
  const maxEntries = options.maxEntries ?? DEFAULT_MAX_ENTRIES
  const limiterId = `agent_${++_limiterSeq}`

  ensureRateLimitTable()

  const cleanupInterval = setInterval(() => {
    const now = Date.now()
    for (const [key, entry] of store) {
      if (now > entry.resetAt) store.delete(key)
    }
    cleanupExpiredEntries()
  }, 60_000)
  if (cleanupInterval.unref) cleanupInterval.unref()

  return function checkAgentRateLimit(request: Request): NextResponse | null {
    if (process.env.MC_DISABLE_RATE_LIMIT === '1' && !options.critical && (process.env.NODE_ENV !== 'production' || process.env.MISSION_CONTROL_TEST_MODE === '1')) return null

    const agentName = (request.headers.get('x-agent-name') || '').trim()
    const key = agentName || `ip:${extractClientIp(request)}`
    const now = Date.now()
    const entry = store.get(key)

    if (!entry || now > entry.resetAt) {
      if (!entry && store.size >= maxEntries) evictOldest(store)
      const newEntry = { count: 1, resetAt: now + options.windowMs }
      store.set(key, newEntry)
      persistRateLimitEntry(key, limiterId, 1, newEntry.resetAt)
      return null
    }

    entry.count++
    persistRateLimitEntry(key, limiterId, entry.count, entry.resetAt)
    if (entry.count > options.maxRequests) {
      try { logSecurityEvent({ event_type: 'rate_limit_hit', severity: 'warning', source: 'rate-limiter', agent_name: agentName || undefined, detail: JSON.stringify({ ip: key }), ip_address: typeof key === 'string' ? key : 'unknown', workspace_id: 1, tenant_id: 1 }) } catch {}
      const who = agentName ? `Agent "${agentName}"` : 'Client'
      return NextResponse.json(
        { error: options.message || `${who} has exceeded the rate limit. Please try again later.` },
        {
          status: 429,
          headers: {
            'Retry-After': String(Math.ceil((entry.resetAt - now) / 1000)),
            'X-RateLimit-Limit': String(options.maxRequests),
            'X-RateLimit-Remaining': '0',
            'X-RateLimit-Reset': String(Math.ceil(entry.resetAt / 1000)),
          },
        }
      )
    }

    return null
  }
}

/** Per-agent heartbeat/status updates: 30/min per agent */
export const agentHeartbeatLimiter = createAgentRateLimiter({
  windowMs: 60_000,
  maxRequests: 30,
  message: 'Agent heartbeat rate limit exceeded.',
})

/** Per-agent task polling: 20/min per agent */
export const agentTaskLimiter = createAgentRateLimiter({
  windowMs: 60_000,
  maxRequests: 20,
  message: 'Agent task polling rate limit exceeded.',
})

// ---------------------------------------------------------------------------
// Keyed rate limiter (arbitrary string key — e.g. user ID)
// ---------------------------------------------------------------------------

export function createKeyedRateLimiter(options: RateLimiterOptions) {
  const store = new Map<string, RateLimitEntry>()
  const maxEntries = options.maxEntries ?? DEFAULT_MAX_ENTRIES
  const limiterId = `keyed_${++_limiterSeq}`

  ensureRateLimitTable()

  const cleanupInterval = setInterval(() => {
    const now = Date.now()
    for (const [key, entry] of store) {
      if (now > entry.resetAt) store.delete(key)
    }
    cleanupExpiredEntries()
  }, 60_000)
  if (cleanupInterval.unref) cleanupInterval.unref()

  return function checkKeyedRateLimit(key: string): NextResponse | null {
    if (process.env.MC_DISABLE_RATE_LIMIT === '1' && !options.critical && (process.env.NODE_ENV !== 'production' || process.env.MISSION_CONTROL_TEST_MODE === '1')) return null

    const now = Date.now()
    const entry = store.get(key)

    if (!entry || now > entry.resetAt) {
      if (!entry && store.size >= maxEntries) evictOldest(store)
      const newEntry = { count: 1, resetAt: now + options.windowMs }
      store.set(key, newEntry)
      persistRateLimitEntry(key, limiterId, 1, newEntry.resetAt)
      return null
    }

    entry.count++
    persistRateLimitEntry(key, limiterId, entry.count, entry.resetAt)
    if (entry.count > options.maxRequests) {
      try { logSecurityEvent({ event_type: 'rate_limit_hit', severity: 'warning', source: 'rate-limiter', detail: JSON.stringify({ key }), ip_address: 'n/a', workspace_id: 1, tenant_id: 1 }) } catch {}
      return NextResponse.json(
        { error: options.message || 'Too many requests. Please try again later.' },
        { status: 429 }
      )
    }

    return null
  }
}

/** Password change: 5/min per user ID (brute-force protection on current_password) */
export const passwordChangeLimiter = createKeyedRateLimiter({
  windowMs: 60_000,
  maxRequests: 5,
  message: 'Too many password change attempts. Try again in a minute.',
  critical: true,
})

/** Self-registration: 5/min per IP (prevent spam registrations) */
export const selfRegisterLimiter = createRateLimiter({
  windowMs: 60_000,
  maxRequests: 5,
  message: 'Too many registration attempts. Please try again later.',
})
