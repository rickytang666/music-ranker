import type { BaseSong } from '$lib/types';
import { SvelteMap } from 'svelte/reactivity';

export const RERANK_PICKS = 5;

export interface Rerank {
	song: BaseSong;
	picksLeft: number;
	opponentIds: number[];
}

// keyed by ranking id: the store outlives page navigation, and one song can be in several rankings
const queues = new SvelteMap<number, Rerank[]>();
const finished = new SvelteMap<number, BaseSong>();

function queueFor(rankingId: number): Rerank[] {
	return queues.get(rankingId) ?? [];
}

function newRerank(song: BaseSong): Rerank {
	return { song, picksLeft: RERANK_PICKS, opponentIds: [] };
}

function find(rankingId: number, songId: number | null): Rerank | undefined {
	return queueFor(rankingId).find((r) => r.song.id === songId);
}

function update(rankingId: number, songId: number, change: (r: Rerank) => Rerank) {
	queues.set(rankingId, queueFor(rankingId).map((r) => (r.song.id === songId ? change(r) : r)));
}

function cancel(rankingId: number, songId: number) {
	queues.set(rankingId, queueFor(rankingId).filter((r) => r.song.id !== songId));
}

function start(rankingId: number, song: BaseSong) {
	if (find(rankingId, song.id)) return;
	if (finished.get(rankingId)?.id === song.id) finished.delete(rankingId);
	queues.set(rankingId, [...queueFor(rankingId), newRerank(song)]);
}

function current(rankingId: number): Rerank | undefined {
	return queueFor(rankingId)[0];
}

// nothing picked means nothing changed, so there is no round to offer more of
function finish(rankingId: number, songId: number) {
	const rerank = find(rankingId, songId);
	if (!rerank) return;
	cancel(rankingId, songId);
	if (rerank.picksLeft < RERANK_PICKS) finished.set(rankingId, rerank.song);
}

function useOpponent(rankingId: number, songId: number, opponentId: number) {
	update(rankingId, songId, (r) => ({ ...r, opponentIds: [...r.opponentIds, opponentId] }));
}

function recordPick(rankingId: number, songId: number, opponentId: number) {
	useOpponent(rankingId, songId, opponentId);
	update(rankingId, songId, (r) => ({ ...r, picksLeft: r.picksLeft - 1 }));
	if (find(rankingId, songId)?.picksLeft === 0) finish(rankingId, songId);
}

function getFinished(rankingId: number): BaseSong | undefined {
	return finished.get(rankingId);
}

function dismissFinished(rankingId: number) {
	finished.delete(rankingId);
}

function keepGoing(rankingId: number) {
	const song = finished.get(rankingId);
	if (!song) return;
	finished.delete(rankingId);
	queues.set(rankingId, [newRerank(song), ...queueFor(rankingId)]);
}

function removeSong(rankingId: number, songId: number) {
	cancel(rankingId, songId);
	if (finished.get(rankingId)?.id === songId) finished.delete(rankingId);
}

function clear(rankingId: number) {
	queues.delete(rankingId);
	finished.delete(rankingId);
}

export const rerankStore = {
	find,
	cancel,
	start,
	current,
	finish,
	useOpponent,
	recordPick,
	getFinished,
	dismissFinished,
	keepGoing,
	removeSong,
	clear
};
