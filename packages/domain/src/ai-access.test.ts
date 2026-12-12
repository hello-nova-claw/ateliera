import { describe, expect, it } from 'vitest';
import {
  aiMayRead,
  openAiAccess,
  parseAiAccessConfig,
  serializeAiAccessConfig,
} from './ai-access';

const note = (aiAccess: string, rooms: string[] = []) => ({
  rooms,
  lifeAreas: [] as string[],
  landscapeAnchor: undefined as string | undefined,
  cardType: 'capture',
  semanticType: 'reflection',
  privacy: { aiAccess },
});

// AiAccessTests.swift holds the same cases; change both together.
describe('aiMayRead', () => {
  const closed = { readable: true, neverRooms: ['inbox'] };

  it.each([
    ['no mark', note('ask', ['uncharted']), openAiAccess, true],
    ['selected', note('selected'), openAiAccess, true],
    ['scoped', note('scoped'), openAiAccess, true],
    ['a note mark', note('never', ['uncharted']), openAiAccess, false],
    ['an unknown mark', note('sometimes'), openAiAccess, false],
    ['a closed room', note('ask', ['inbox']), closed, false],
    [
      'one closed room of two',
      note('ask', ['uncharted', 'inbox']),
      closed,
      false,
    ],
    ['an open mark in a closed room', note('scoped', ['inbox']), closed, false],
    ['another room', note('ask', ['uncharted']), closed, true],
    ['no room', note('ask'), closed, true],
    [
      'an unreadable config',
      note('scoped'),
      { readable: false, neverRooms: [] },
      false,
    ],
  ])('%s', (_name, subject, access, expected) => {
    expect(aiMayRead(subject, access)).toBe(expected);
  });
});

// A closed room covers every note the person sees in it, however the note got there.
describe('a closed room', () => {
  const closing = (...neverRooms: string[]) => ({ readable: true, neverRooms });
  const anchored = {
    ...note('ask', ['inbox']),
    lifeAreas: ['home'],
    landscapeAnchor: 'vision',
  };

  it.each([
    ['the key cards are saved under', note('ask', ['life-landscape'])],
    ['the older key', note('ask', ['landscape'])],
    ['a note from another room on the board', anchored],
  ])('keeps the Landscape closed for %s', (_name, subject) => {
    expect(aiMayRead(subject, closing('landscape'))).toBe(false);
    expect(aiMayRead(subject, closing('life-landscape'))).toBe(false);
    expect(aiMayRead(subject, closing('uncharted'))).toBe(true);
  });

  it('leaves a note with an area but no anchor, or the reverse, off the board', () => {
    const closed = closing('landscape');
    expect(aiMayRead({ ...anchored, lifeAreas: [] }, closed)).toBe(true);
    expect(aiMayRead({ ...anchored, landscapeAnchor: undefined }, closed)).toBe(
      true,
    );
  });

  it('covers an identity statement kept only on the Foyer', () => {
    const closed = closing('identity-studio');
    const onFoyer = note('ask', ['foyer']);
    expect(aiMayRead({ ...onFoyer, cardType: 'identity' }, closed)).toBe(false);
    expect(aiMayRead({ ...onFoyer, cardType: 'season' }, closed)).toBe(true);
  });

  // These rooms show a note by its type, whatever its `rooms` says.
  it.each([
    ['reflection-garden', { semanticType: 'reflection' }],
    ['reflection-garden', { semanticType: 'celebration' }],
    ['uncharted', { semanticType: 'uncharted' }],
    ['current-season', { cardType: 'season' }],
  ])('closes %s for a note it shows by type: %o', (room, type) => {
    const subject = { ...note('ask', ['inbox']), semanticType: 'growth' };
    expect(aiMayRead(subject, closing(room))).toBe(true);
    expect(aiMayRead({ ...subject, ...type }, closing(room))).toBe(false);
    expect(aiMayRead({ ...subject, ...type }, closing('wisdom-garden'))).toBe(
      true,
    );
  });
});

describe('the AI access config', () => {
  it('serializes with a trailing newline', () => {
    expect(serializeAiAccessConfig([])).toBe(
      '{\n  "version": 1,\n  "neverRooms": []\n}\n',
    );
    expect(serializeAiAccessConfig(['inbox', 'uncharted'])).toBe(
      '{\n  "version": 1,\n  "neverRooms": [\n    "inbox",\n    "uncharted"\n  ]\n}\n',
    );
  });

  it('round-trips', () => {
    expect(parseAiAccessConfig(serializeAiAccessConfig(['inbox']))).toEqual({
      readable: true,
      neverRooms: ['inbox'],
    });
  });

  it.each([
    ['broken JSON', '{'],
    ['not an object', '[]'],
    ['null', 'null'],
    ['a newer version', '{"version":2,"neverRooms":[]}'],
    ['no rooms', '{"version":1}'],
    ['rooms that are not a list', '{"version":1,"neverRooms":"inbox"}'],
    ['a room that is not text', '{"version":1,"neverRooms":[1]}'],
  ])('closes everything for %s', (_name, text) => {
    expect(parseAiAccessConfig(text)).toEqual({
      readable: false,
      neverRooms: [],
    });
  });
});
