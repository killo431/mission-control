'use client'

/**
 * Reusable localStorage persistence helpers.
 *
 * Each function wraps the try/catch pattern scattered across the Zustand store
 * and provides a consistent API for reading/writing typed values.
 */

function isClient(): boolean {
  return typeof window !== 'undefined'
}

/**
 * Read a value from localStorage, returning `fallback` if unavailable or on error.
 */
export function loadPersisted<T>(key: string, fallback: T): T {
  if (!isClient()) return fallback
  try {
    const raw = localStorage.getItem(key)
    if (raw === null) return fallback
    return JSON.parse(raw) as T
  } catch {
    return fallback
  }
}

/**
 * Write a value to localStorage. Silently ignores errors (SSR, quota, etc.).
 */
export function savePersisted<T>(key: string, value: T): void {
  if (!isClient()) return
  try {
    localStorage.setItem(key, JSON.stringify(value))
  } catch {}
}

/**
 * Remove a value from localStorage. Silently ignores errors.
 */
export function clearPersisted(key: string): void {
  if (!isClient()) return
  try {
    localStorage.removeItem(key)
  } catch {}
}

/**
 * Read a raw string from localStorage (for non-JSON values like version strings).
 */
export function loadPersistedRaw(key: string, fallback: string | null): string | null {
  if (!isClient()) return fallback
  try {
    return localStorage.getItem(key) ?? fallback
  } catch {
    return fallback
  }
}

/**
 * Write a raw string to localStorage (for non-JSON values).
 */
export function savePersistedRaw(key: string, value: string): void {
  if (!isClient()) return
  try {
    localStorage.setItem(key, value)
  } catch {}
}
