/**
 * Payload -> ordered cards. The server decides which cards exist
 * (`payload.deck`, already in deck order after skip rules); this
 * module only attaches copy so the view and the share renderer read
 * one shape. Window-free, unit-tested.
 */
import type { WrappedCardId, WrappedPayload } from '../types';
import { copyFor, type CardCopy } from './wrapped-copy';

export interface WrappedCard {
  id: WrappedCardId;
  copy: CardCopy;
}

export function buildDeck(payload: WrappedPayload): WrappedCard[] {
  return payload.deck.map((id) => ({ id, copy: copyFor(id, payload) }));
}

/** `#/wrapped?year=YYYY` for the year arrows. */
export function wrappedHref(year: number): string {
  return `#/wrapped?year=${year}`;
}
