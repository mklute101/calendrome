/**
 * Layout preferences: where in the day and week an envelope's blocks
 * should land when `propose_week_layout` lays out a week.
 *
 * Three layers, all optional, all stored as JSON in the `settings`
 * key/value table (no schema of their own):
 *
 *  - Layout config (one row): the named day parts and their wall-clock
 *    bounds, the monthly daylight table, and the scoring weights.
 *  - Day shape (one row per category): which kind of work each day
 *    part suits, as weights per energy tag. "Deep work in the morning"
 *    is `{ morning: { deep: 1 } }`.
 *  - Envelope preferences (one row per project or goal): day-part
 *    weights, hard "never" windows, block length, count and spacing
 *    limits, preferred days, an energy tag, daylight-only, and whether the
 *    category window bounds it.
 *
 * With nothing set, every score is zero and the proposer falls back
 * to its neutral order (lightest day first, earliest free slot), which
 * is the behaviour it had before preferences existed.
 *
 * Soft preferences are weights in [-1, 1]: positive pulls a block
 * toward a day part, negative marks it as avoided. A block is never
 * proposed in a slot whose net score is negative; that need comes
 * back as unplaced with the reason. Hard constraints (never windows,
 * only_days, daylight_only) are never broken.
 */
import type { DB } from './db/connection.js';
import { now } from './clock.js';

export type EnergyTag = 'deep' | 'light' | 'passive';
export const ENERGY_TAGS: EnergyTag[] = ['deep', 'light', 'passive'];

export type PrefEnvelopeType = 'project' | 'goal';

export interface DayPartBounds {
  /** Wall-clock 'HH:MM', inclusive. */
  start: string;
  /** Wall-clock 'HH:MM', exclusive. '24:00' is allowed. */
  end: string;
}

export interface DaylightBounds {
  sunrise: string;
  sunset: string;
}

export interface LayoutConfig {
  /** Named, non-overlapping parts of the day. Time outside every part is unnamed and scores zero. */
  day_parts: Record<string, DayPartBounds>;
  /** Wall-clock sunrise/sunset per month ('1'..'12') for daylight_only envelopes. */
  daylight: Record<string, DaylightBounds>;
  /** Minutes already on a day that cost one full point of score (spreads an envelope across days). */
  spread_scale_minutes: number;
  /** Bonus added when a block lands on one of the envelope's preferred days. */
  preferred_day_bonus: number;
}

export interface NeverWindow {
  /** 0=Sun..6=Sat. Omitted = every day. */
  days?: number[];
  start: string;
  end: string;
}

export interface LayoutPreferences {
  /** Weight per day part, -1..1. */
  day_parts?: Record<string, number>;
  /** Hard: no block may overlap these wall-clock windows. */
  never?: NeverWindow[];
  min_block_minutes?: number;
  max_block_minutes?: number;
  max_blocks_per_day?: number;
  /**
   * Hard: at least this long between two proposed blocks of the same
   * envelope, so "short blocks" stay short instead of sitting back to
   * back.
   */
  min_gap_minutes?: number;
  /** Soft: 0=Sun..6=Sat. */
  preferred_days?: number[];
  /** Hard: 0=Sun..6=Sat. */
  only_days?: number[];
  /** Matched against the category's day shape. */
  energy?: EnergyTag;
  /** Hard: only between the month's sunrise and sunset. */
  daylight_only?: boolean;
  /**
   * 'category' (default) keeps proposals inside the category window
   * and announced open time. 'any' lets this envelope use any free
   * hour of the week: windows are guidelines, and an early-morning
   * activity may live outside an evenings-and-weekends window.
   */
  window?: 'category' | 'any';
}

/** Day part -> energy tag -> weight (-1..1). */
export type DayShape = Record<string, Partial<Record<EnergyTag, number>>>;

// Generic northern mid-latitude wall-clock values (daylight saving
// applied in the summer months). Replace per user with
// set_layout_config; nothing is fetched from the network.
export const DEFAULT_DAYLIGHT: Record<string, DaylightBounds> = {
  '1': { sunrise: '07:30', sunset: '17:15' },
  '2': { sunrise: '07:00', sunset: '17:45' },
  '3': { sunrise: '07:15', sunset: '19:15' },
  '4': { sunrise: '06:30', sunset: '19:45' },
  '5': { sunrise: '06:00', sunset: '20:15' },
  '6': { sunrise: '05:45', sunset: '20:30' },
  '7': { sunrise: '06:00', sunset: '20:30' },
  '8': { sunrise: '06:30', sunset: '20:00' },
  '9': { sunrise: '07:00', sunset: '19:15' },
  '10': { sunrise: '07:30', sunset: '18:30' },
  '11': { sunrise: '07:00', sunset: '17:00' },
  '12': { sunrise: '07:30', sunset: '16:45' },
};

export const DEFAULT_LAYOUT_CONFIG: LayoutConfig = {
  day_parts: {
    early_morning: { start: '05:00', end: '08:00' },
    morning: { start: '08:00', end: '12:00' },
    midday: { start: '12:00', end: '14:00' },
    afternoon: { start: '14:00', end: '17:00' },
    evening: { start: '17:00', end: '22:00' },
  },
  daylight: DEFAULT_DAYLIGHT,
  spread_scale_minutes: 240,
  preferred_day_bonus: 0.25,
};

const CONFIG_KEY = 'layout_config';
const shapeKey = (categoryId: string) => `layout_day_shape:${categoryId}`;
const prefsKey = (type: PrefEnvelopeType, id: string) => `layout_prefs:${type}:${id}`;

const HHMM = /^([01]\d|2[0-3]):[0-5]\d$/;

/** Minutes since local midnight for 'HH:MM' ('24:00' allowed as an end). */
export function hhmmToMinutes(value: string, label: string, allow24 = false): number {
  if (allow24 && value === '24:00') return 1440;
  if (typeof value !== 'string' || !HHMM.test(value)) {
    throw new Error(`${label} must be 'HH:MM', got: ${String(value)}`);
  }
  return Number(value.slice(0, 2)) * 60 + Number(value.slice(3, 5));
}

function readJson<T>(db: DB, key: string): T | null {
  const row = db.prepare('SELECT value FROM settings WHERE key = ?').get(key) as
    | { value: string }
    | undefined;
  if (!row) return null;
  try {
    return JSON.parse(row.value) as T;
  } catch {
    return null;
  }
}

function writeJson(db: DB, key: string, value: unknown): void {
  db.prepare(
    `INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)
     ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
  ).run(key, JSON.stringify(value), now());
}

function deleteKey(db: DB, key: string): void {
  db.prepare('DELETE FROM settings WHERE key = ?').run(key);
}

function assertWeight(value: unknown, label: string): void {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < -1 || value > 1) {
    throw new Error(`${label} must be a number between -1 and 1, got: ${String(value)}`);
  }
}

function assertDays(value: unknown, label: string): void {
  if (
    !Array.isArray(value) ||
    value.some((d) => !Number.isInteger(d) || d < 0 || d > 6) ||
    new Set(value).size !== value.length
  ) {
    throw new Error(`${label} must be distinct weekday numbers 0 (Sun) to 6 (Sat)`);
  }
}

// ---------------------------------------------------------------------------
// Layout config.
// ---------------------------------------------------------------------------

export function getLayoutConfig(db: DB): LayoutConfig {
  const stored = readJson<Partial<LayoutConfig>>(db, CONFIG_KEY) ?? {};
  return {
    day_parts: stored.day_parts ?? { ...DEFAULT_LAYOUT_CONFIG.day_parts },
    daylight: { ...DEFAULT_LAYOUT_CONFIG.daylight, ...(stored.daylight ?? {}) },
    spread_scale_minutes: stored.spread_scale_minutes ?? DEFAULT_LAYOUT_CONFIG.spread_scale_minutes,
    preferred_day_bonus: stored.preferred_day_bonus ?? DEFAULT_LAYOUT_CONFIG.preferred_day_bonus,
  };
}

export function validateDayParts(parts: Record<string, DayPartBounds>): void {
  const spans: { name: string; start: number; end: number }[] = [];
  for (const [name, bounds] of Object.entries(parts)) {
    if (!/^[a-z][a-z0-9_]*$/.test(name)) {
      throw new Error(`day part name must be lower_snake_case, got: ${name}`);
    }
    const start = hhmmToMinutes(bounds?.start, `day part ${name} start`);
    const end = hhmmToMinutes(bounds?.end, `day part ${name} end`, true);
    if (end <= start) throw new Error(`day part ${name} must end after it starts`);
    spans.push({ name, start, end });
  }
  spans.sort((a, b) => a.start - b.start);
  for (let i = 1; i < spans.length; i++) {
    if (spans[i].start < spans[i - 1].end) {
      throw new Error(`day parts ${spans[i - 1].name} and ${spans[i].name} overlap`);
    }
  }
}

/**
 * Patch the layout config. `day_parts` replaces the whole set (the
 * names are what preferences and day shapes refer to); `daylight`
 * merges per month. Everything is validated before anything is saved.
 */
export function setLayoutConfig(db: DB, patch: Partial<LayoutConfig>): LayoutConfig {
  const current = getLayoutConfig(db);
  const next: LayoutConfig = {
    day_parts: patch.day_parts ?? current.day_parts,
    daylight: { ...current.daylight, ...(patch.daylight ?? {}) },
    spread_scale_minutes: patch.spread_scale_minutes ?? current.spread_scale_minutes,
    preferred_day_bonus: patch.preferred_day_bonus ?? current.preferred_day_bonus,
  };
  validateDayParts(next.day_parts);
  for (const [month, bounds] of Object.entries(next.daylight)) {
    if (!/^([1-9]|1[0-2])$/.test(month)) throw new Error(`daylight month must be 1 to 12, got: ${month}`);
    const rise = hhmmToMinutes(bounds?.sunrise, `daylight ${month} sunrise`);
    const set = hhmmToMinutes(bounds?.sunset, `daylight ${month} sunset`, true);
    if (set <= rise) throw new Error(`daylight ${month}: sunset must be after sunrise`);
  }
  if (
    !Number.isFinite(next.spread_scale_minutes) ||
    next.spread_scale_minutes < 15 ||
    next.spread_scale_minutes > 10_080
  ) {
    throw new Error('spread_scale_minutes must be between 15 and 10080');
  }
  if (!Number.isFinite(next.preferred_day_bonus) || next.preferred_day_bonus < 0 || next.preferred_day_bonus > 1) {
    throw new Error('preferred_day_bonus must be between 0 and 1');
  }
  writeJson(db, CONFIG_KEY, next);
  return next;
}

// ---------------------------------------------------------------------------
// Day shape per category.
// ---------------------------------------------------------------------------

export function getDayShape(db: DB, categoryId: string): DayShape | null {
  return readJson<DayShape>(db, shapeKey(categoryId));
}

/** Replace a category's day shape; null clears it. */
export function setDayShape(db: DB, categoryId: string, shape: DayShape | null): DayShape | null {
  const exists = db.prepare('SELECT 1 FROM categories WHERE id = ?').get(categoryId);
  if (!exists) throw new Error(`category not found: ${categoryId}`);
  if (shape === null) {
    deleteKey(db, shapeKey(categoryId));
    return null;
  }
  if (typeof shape !== 'object' || Array.isArray(shape)) throw new Error('day shape must be an object');
  const parts = getLayoutConfig(db).day_parts;
  for (const [part, weights] of Object.entries(shape)) {
    if (!(part in parts)) {
      throw new Error(`unknown day part: ${part} (known: ${Object.keys(parts).join(', ')})`);
    }
    for (const [tag, weight] of Object.entries(weights ?? {})) {
      if (!ENERGY_TAGS.includes(tag as EnergyTag)) {
        throw new Error(`unknown energy tag: ${tag} (known: ${ENERGY_TAGS.join(', ')})`);
      }
      assertWeight(weight, `day shape ${part}.${tag}`);
    }
  }
  writeJson(db, shapeKey(categoryId), shape);
  return shape;
}

// ---------------------------------------------------------------------------
// Envelope preferences.
// ---------------------------------------------------------------------------

const PREF_KEYS: (keyof LayoutPreferences)[] = [
  'day_parts',
  'never',
  'min_block_minutes',
  'max_block_minutes',
  'max_blocks_per_day',
  'min_gap_minutes',
  'preferred_days',
  'only_days',
  'energy',
  'daylight_only',
  'window',
];

export function validateLayoutPreferences(db: DB, prefs: LayoutPreferences): void {
  if (typeof prefs !== 'object' || prefs === null || Array.isArray(prefs)) {
    throw new Error('preferences must be an object');
  }
  for (const key of Object.keys(prefs)) {
    if (!PREF_KEYS.includes(key as keyof LayoutPreferences)) {
      throw new Error(`unknown preference: ${key} (known: ${PREF_KEYS.join(', ')})`);
    }
  }
  const parts = getLayoutConfig(db).day_parts;
  if (prefs.day_parts !== undefined) {
    for (const [part, weight] of Object.entries(prefs.day_parts)) {
      if (!(part in parts)) {
        throw new Error(`unknown day part: ${part} (known: ${Object.keys(parts).join(', ')})`);
      }
      assertWeight(weight, `day_parts.${part}`);
    }
  }
  if (prefs.never !== undefined) {
    if (!Array.isArray(prefs.never)) throw new Error('never must be an array of windows');
    prefs.never.forEach((w, i) => {
      const start = hhmmToMinutes(w?.start, `never[${i}].start`);
      const end = hhmmToMinutes(w?.end, `never[${i}].end`, true);
      if (end <= start) throw new Error(`never[${i}] must end after it starts (split an overnight window in two)`);
      if (w.days !== undefined) assertDays(w.days, `never[${i}].days`);
    });
  }
  const isBlock = (v: unknown) => Number.isInteger(v) && (v as number) >= 15 && (v as number) % 15 === 0;
  if (prefs.min_block_minutes !== undefined && !isBlock(prefs.min_block_minutes)) {
    throw new Error('min_block_minutes must be a multiple of 15, at least 15');
  }
  if (prefs.max_block_minutes !== undefined && !isBlock(prefs.max_block_minutes)) {
    throw new Error('max_block_minutes must be a multiple of 15, at least 15');
  }
  if (
    prefs.min_block_minutes !== undefined &&
    prefs.max_block_minutes !== undefined &&
    prefs.max_block_minutes < prefs.min_block_minutes
  ) {
    throw new Error('max_block_minutes must be >= min_block_minutes');
  }
  if (
    prefs.max_blocks_per_day !== undefined &&
    (!Number.isInteger(prefs.max_blocks_per_day) || prefs.max_blocks_per_day < 1)
  ) {
    throw new Error('max_blocks_per_day must be a positive integer');
  }
  if (
    prefs.min_gap_minutes !== undefined &&
    (!Number.isInteger(prefs.min_gap_minutes) || prefs.min_gap_minutes < 15 || prefs.min_gap_minutes % 15 !== 0)
  ) {
    throw new Error('min_gap_minutes must be a multiple of 15, at least 15');
  }
  if (prefs.preferred_days !== undefined) assertDays(prefs.preferred_days, 'preferred_days');
  if (prefs.only_days !== undefined) {
    assertDays(prefs.only_days, 'only_days');
    if (prefs.only_days.length === 0) throw new Error('only_days cannot be empty');
  }
  if (prefs.energy !== undefined && !ENERGY_TAGS.includes(prefs.energy)) {
    throw new Error(`energy must be one of ${ENERGY_TAGS.join(', ')}`);
  }
  if (prefs.daylight_only !== undefined && typeof prefs.daylight_only !== 'boolean') {
    throw new Error('daylight_only must be a boolean');
  }
  if (prefs.window !== undefined && prefs.window !== 'category' && prefs.window !== 'any') {
    throw new Error("window must be 'category' or 'any'");
  }
}

function assertEnvelope(db: DB, type: PrefEnvelopeType, id: string): void {
  if (type !== 'project' && type !== 'goal') {
    throw new Error(`envelope_type must be project or goal, got: ${String(type)}`);
  }
  const found =
    type === 'project'
      ? db.prepare('SELECT 1 FROM projects WHERE id = ?').get(id)
      : db.prepare('SELECT 1 FROM goals WHERE id = ?').get(Number(id));
  if (!found) throw new Error(`${type} not found: ${id}`);
}

export function getLayoutPreferences(db: DB, type: PrefEnvelopeType, id: string): LayoutPreferences | null {
  return readJson<LayoutPreferences>(db, prefsKey(type, id));
}

/**
 * Set an envelope's preferences. The patch merges over what is
 * stored; a key set to null is removed. `null` for the whole patch
 * clears every preference for the envelope.
 */
export function setLayoutPreferences(
  db: DB,
  type: PrefEnvelopeType,
  id: string,
  patch: { [K in keyof LayoutPreferences]?: LayoutPreferences[K] | null } | null,
): LayoutPreferences | null {
  assertEnvelope(db, type, id);
  if (patch === null) {
    deleteKey(db, prefsKey(type, id));
    return null;
  }
  if (typeof patch !== 'object' || Array.isArray(patch)) throw new Error('preferences must be an object');
  const merged: Record<string, unknown> = { ...(getLayoutPreferences(db, type, id) ?? {}) };
  for (const [key, value] of Object.entries(patch)) {
    if (value === null) delete merged[key];
    else merged[key] = value;
  }
  validateLayoutPreferences(db, merged as LayoutPreferences);
  if (Object.keys(merged).length === 0) {
    deleteKey(db, prefsKey(type, id));
    return null;
  }
  writeJson(db, prefsKey(type, id), merged);
  return merged as LayoutPreferences;
}

export interface StoredPreferences {
  envelope_type: PrefEnvelopeType;
  envelope_id: string;
  preferences: LayoutPreferences;
}

export function listLayoutPreferences(db: DB): StoredPreferences[] {
  const rows = db
    .prepare("SELECT key, value FROM settings WHERE key LIKE 'layout_prefs:%' ORDER BY key")
    .all() as { key: string; value: string }[];
  const out: StoredPreferences[] = [];
  for (const row of rows) {
    const [, type, ...rest] = row.key.split(':');
    try {
      out.push({
        envelope_type: type as PrefEnvelopeType,
        envelope_id: rest.join(':'),
        preferences: JSON.parse(row.value) as LayoutPreferences,
      });
    } catch {
      // An unreadable row is ignored rather than failing the read.
    }
  }
  return out;
}

export function listDayShapes(db: DB): Record<string, DayShape> {
  const rows = db
    .prepare("SELECT key, value FROM settings WHERE key LIKE 'layout_day_shape:%' ORDER BY key")
    .all() as { key: string; value: string }[];
  const out: Record<string, DayShape> = {};
  for (const row of rows) {
    try {
      out[row.key.slice('layout_day_shape:'.length)] = JSON.parse(row.value) as DayShape;
    } catch {
      // Ignored, as above.
    }
  }
  return out;
}
