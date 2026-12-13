import { aiAccessLevels } from './note';

export const AI_ACCESS_CONFIG_PATH = '.studio/config/ai-access.json';

/** Which rooms the person keeps from any AI, on the device or off it. */
export interface AiAccessConfig {
  /** False when the file exists but can't be understood, which closes every note. */
  readable: boolean;
  neverRooms: readonly string[];
}

/** The parts of a note the rule reads. */
export interface AiAccessNote {
  rooms: readonly string[];
  lifeAreas: readonly string[];
  landscapeAnchor?: string | undefined;
  cardType: string;
  semanticType: string;
  privacy: { aiAccess: string };
}

/** What applies when the vault has no config file: no room is closed. */
export const openAiAccess: AiAccessConfig = { readable: true, neverRooms: [] };

const unreadable: AiAccessConfig = { readable: false, neverRooms: [] };

/**
 * Whether any AI or memory service may be given this note. The stricter mark wins, and
 * anything unrecognised counts as closed, so a mistake keeps a note in rather than out.
 *
 * True is a ceiling, not consent: `ask` and `selected` notes still need the person to
 * hand them over each time.
 */
export function aiMayRead(note: AiAccessNote, config: AiAccessConfig): boolean {
  if (!config.readable) return false;
  const { aiAccess } = note.privacy;
  if (aiAccess === 'never') return false;
  if (!aiAccessLevels.some((level) => level === aiAccess)) return false;
  const closed = new Set(config.neverRooms.map(canonicalRoom));
  return !roomsShowing(note).some((room) => closed.has(room));
}

/** Landscape cards are saved under `life-landscape`; other notes use the room's own key. */
function canonicalRoom(room: string): string {
  return room === 'life-landscape' ? 'landscape' : room;
}

/** Every room the person sees this note in, which is more than its `rooms` says. */
function roomsShowing(note: AiAccessNote): string[] {
  const rooms = note.rooms.map(canonicalRoom);
  if (note.landscapeAnchor !== undefined && note.lifeAreas.length > 0)
    rooms.push('landscape');
  if (note.cardType === 'identity' && rooms.includes('foyer'))
    rooms.push('identity-studio');
  if (note.semanticType === 'reflection' || note.semanticType === 'celebration')
    rooms.push('reflection-garden');
  if (note.semanticType === 'uncharted') rooms.push('uncharted');
  if (note.cardType === 'season') rooms.push('current-season');
  return rooms;
}

export function serializeAiAccessConfig(neverRooms: readonly string[]): string {
  return `${JSON.stringify({ version: 1, neverRooms }, null, 2)}\n`;
}

export function parseAiAccessConfig(text: string): AiAccessConfig {
  let stored: unknown;
  try {
    stored = JSON.parse(text);
  } catch {
    return unreadable;
  }
  if (typeof stored !== 'object' || stored === null) return unreadable;
  const { version, neverRooms } = stored as Record<string, unknown>;
  if (version !== 1 || !Array.isArray(neverRooms)) return unreadable;
  if (!neverRooms.every((room) => typeof room === 'string')) return unreadable;
  return { readable: true, neverRooms };
}
