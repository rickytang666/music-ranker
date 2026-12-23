import type { BaseSong } from '$lib/types';
import { SvelteMap } from 'svelte/reactivity';

export type FlagType = 'overrated' | 'underrated' | 'unsure';

export interface QueuedPair {
	song_a: BaseSong;
	song_b: BaseSong;
}

// keyed by ranking id: the store outlives page navigation, and one song can be in several rankings
const queues = new SvelteMap<number, QueuedPair[]>();
const flags = new SvelteMap<string, FlagType>();

const flagKey = (rankingId: number, songId: number) => `${rankingId}:${songId}`;

function pairsFor(rankingId: number): QueuedPair[] {
	return queues.get(rankingId) ?? [];
}

// the flagged song is always song_a, so a flag ends with its last queued pair
function setPairs(rankingId: number, pairs: QueuedPair[]) {
	const dropped = pairsFor(rankingId).filter((p) => !pairs.includes(p));
	queues.set(rankingId, pairs);
	for (const { song_a } of dropped) {
		if (!pairs.some((p) => p.song_a.id === song_a.id)) flags.delete(flagKey(rankingId, song_a.id));
	}
}

function enqueue(rankingId: number, pairs: QueuedPair[], songId: number, type: FlagType) {
	queues.set(rankingId, [...pairsFor(rankingId), ...pairs]);
	flags.set(flagKey(rankingId, songId), type);
}

function dequeue(rankingId: number): QueuedPair | undefined {
	const [first, ...rest] = pairsFor(rankingId);
	if (first) setPairs(rankingId, rest);
	return first;
}

function queueLength(rankingId: number): number {
	return pairsFor(rankingId).length;
}

function isFlagged(rankingId: number, songId: number): boolean {
	return flags.has(flagKey(rankingId, songId));
}

function getFlagType(rankingId: number, songId: number): FlagType | undefined {
	return flags.get(flagKey(rankingId, songId));
}

function clearFlag(rankingId: number, songId: number) {
	setPairs(rankingId, pairsFor(rankingId).filter((p) => p.song_a.id !== songId));
	flags.delete(flagKey(rankingId, songId));
}

function removeSong(rankingId: number, songId: number) {
	setPairs(
		rankingId,
		pairsFor(rankingId).filter((p) => p.song_a.id !== songId && p.song_b.id !== songId)
	);
	flags.delete(flagKey(rankingId, songId));
}

export const matchupStore = { enqueue, dequeue, queueLength, isFlagged, getFlagType, clearFlag, removeSong };
