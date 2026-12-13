import { clsx, type ClassValue } from "clsx"
import { twMerge } from "tailwind-merge"

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs))
}

/**
 * Typed boundary for database rows. Supabase returns nullable columns as `T | null`,
 * while several component state types declare them as non-null. Rather than silencing
 * the compiler with `any`, rows are narrowed here, in one greppable place, so the
 * remaining mismatches can be tightened table by table.
 */
export function asRows<T>(rows: unknown): T[] {
  return (rows ?? []) as T[]
}

export function asRow<T>(row: unknown): T {
  return row as T
}

/** Format a possibly-null ISO date string; returns an em dash when missing or invalid. */
export function formatDate(value: string | null | undefined, locale?: string): string {
  if (!value) return '—'
  const d = new Date(value)
  return Number.isNaN(d.getTime()) ? '—' : d.toLocaleDateString(locale)
}
