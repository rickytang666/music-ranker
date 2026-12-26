<script lang="ts">
	import { IconSearch, IconLoader2 } from '@tabler/icons-svelte';
	import { api, describeError } from '$lib/api';
	import type { ImportSong } from '$lib/types';
	import ArtistSongs, { type ArtistAlbum } from './ArtistSongs.svelte';
	import ImportItem from './ImportItem.svelte';
	import Modal from './Modal.svelte';

	interface AlbumResult {
		id: string;
		name: string;
		artist_name: string;
		image_url: string | null;
		release_date?: string;
	}

	interface ArtistResult {
		id: string;
		name: string;
		image_url: string | null;
	}

	let {
		rankingId,
		rankingName,
		onClose,
		onAdded
	}: {
		rankingId: number;
		rankingName: string;
		onClose: () => void;
		onAdded: () => void;
	} = $props();

	// the backend rejects more than this
	const ALBUM_BATCH = 20;

	type Mode = 'song' | 'album' | 'artist';
	type Phase = 'idle' | 'searching' | 'results' | 'loading' | 'artist-songs' | 'tracks' | 'no-results' | 'error';

	let mode = $state<Mode>('song');
	let phase = $state<Phase>('idle');
	let query = $state('');
	let errorMsg = $state('');
	let errorRetryable = $state(false);
	let retryAction: (() => void) | null = null;

	// one place to turn a thrown value into a message, a console record and a retry
	function fail(op: string, e: unknown, retry: (() => void) | null = null) {
		console.error(`[song import] ${op} failed`, e);
		const described = describeError(e, {
			subject: 'spotify',
			forbiddenHint: 'you may need to reconnect your account.'
		});
		errorMsg = described.message;
		errorRetryable = described.retryable && retry !== null;
		retryAction = retry;
		phase = 'error';
	}
	let loadingMsg = $state('loading…');
	let saving = $state(false);

	let songResults = $state<ImportSong[]>([]);
	let albumResults = $state<AlbumResult[]>([]);
	let artistResults = $state<ArtistResult[]>([]);
	let selectedItems = $state(new Set<string>());

	let tracks = $state<ImportSong[]>([]);
	let missingAlbums = $state(0);
	let artistAlbums = $state<ArtistAlbum[]>([]);
	let artistRequest = 0;
	let selectedTracks = $state(new Set<number>());

	let searchTimer: ReturnType<typeof setTimeout>;
	let searchInput = $state<HTMLInputElement | null>(null);

	// autofocus does not fire on a node mounted after load, so focus it here
	$effect(() => {
		searchInput?.focus();
	});

	const placeholders: Record<Mode, string> = {
		song: 'Search for a song…',
		album: 'Search for an album…',
		artist: 'Search for an artist…'
	};

	function switchMode(m: Mode) {
		if (mode === m) return;
		artistRequest++;
		mode = m;
		query = '';
		phase = 'idle';
		songResults = [];
		albumResults = [];
		artistResults = [];
		selectedItems = new Set();
		tracks = [];
		selectedTracks = new Set();
		clearTimeout(searchTimer);
	}

	function onInput() {
		artistRequest++;
		clearTimeout(searchTimer);
		const q = query.trim();
		if (!q) { phase = 'idle'; return; }
		phase = 'searching';
		searchTimer = setTimeout(() => doSearch(q), 400);
	}

	async function doSearch(q: string) {
		selectedItems = new Set();
		selectedTracks = new Set();
		try {
			if (mode === 'song') {
				const r = await api.get<ImportSong[]>(`/api/v1/spotify/search/tracks?q=${encodeURIComponent(q)}`);
				songResults = r;
				phase = r.length ? 'results' : 'no-results';
			} else if (mode === 'album') {
				const r = await api.get<AlbumResult[]>(`/api/v1/spotify/search/albums?q=${encodeURIComponent(q)}`);
				albumResults = r;
				phase = r.length ? 'results' : 'no-results';
			} else {
				const r = await api.get<ArtistResult[]>(`/api/v1/spotify/search/artists?q=${encodeURIComponent(q)}`);
				artistResults = r;
				phase = r.length ? 'results' : 'no-results';
			}
		} catch (e) {
			fail('search', e, () => doSearch(q));
		}
	}

	function toggleSetItem<T>(set: Set<T>, id: T): Set<T> {
		// eslint-disable-next-line svelte/prefer-svelte-reactivity
		const next = new Set(set);
		if (next.has(id)) { next.delete(id); } else { next.add(id); }
		return next;
	}

	function toggleItem(id: string) {
		selectedItems = toggleSetItem(selectedItems, id);
	}

	function toggleTrack(id: number) {
		selectedTracks = toggleSetItem(selectedTracks, id);
	}

	function toggleAllTracks() {
		selectedTracks =
			selectedTracks.size === tracks.length ? new Set() : new Set(tracks.map((t) => t.id));
	}

	function selectSuggested() {
		selectedTracks = new Set(
			artistAlbums.flatMap((a) => a.tracks).filter((t) => !t.skip_reason).map((t) => t.id)
		);
	}

	async function loadArtistSongs(artistId: string) {
		// a late reply must not replace what was opened since
		const request = ++artistRequest;
		loadingMsg = 'loading songs…';
		phase = 'loading';
		try {
			const r = await api.get<{ albums: ArtistAlbum[]; missing_albums: number }>(`/api/v1/spotify/artists/${artistId}/tracks`);
			if (request !== artistRequest) return;
			artistAlbums = r.albums;
			missingAlbums = r.missing_albums;
			selectSuggested();
			phase = r.albums.length ? 'artist-songs' : 'no-results';
		} catch (e) {
			if (request === artistRequest) fail('load artist songs', e, () => loadArtistSongs(artistId));
		}
	}

	async function loadTracks() {
		if (!selectedItems.size) return;
		loadingMsg = `loading ${selectedItems.size} album${selectedItems.size > 1 ? 's' : ''}…`;
		phase = 'loading';
		try {
			const ids = albumResults.filter((a) => selectedItems.has(a.id)).map((a) => a.id);
			const batches: { songs: ImportSong[]; missing_albums: number }[] = [];
			// one batch at a time, a burst of requests is what gets us rate limited
			for (let i = 0; i < ids.length; i += ALBUM_BATCH) {
				const batch = ids.slice(i, i + ALBUM_BATCH).join(',');
				batches.push(await api.get<(typeof batches)[number]>(`/api/v1/spotify/albums/tracks?ids=${batch}`));
			}
			// eslint-disable-next-line svelte/prefer-svelte-reactivity
		const seen = new Set<number>();
			missingAlbums = batches.reduce((sum, b) => sum + b.missing_albums, 0);
			tracks = batches.flatMap((b) => b.songs).filter((t) => {
				if (seen.has(t.id)) return false;
				seen.add(t.id);
				return true;
			});
			selectedTracks = new Set(tracks.map((t) => t.id));
			phase = 'tracks';
		} catch (e) {
			fail('load tracks', e, () => loadTracks());
		}
	}

	function backToResults() {
		phase = 'results';
		tracks = [];
		artistAlbums = [];
		selectedTracks = new Set();
	}

	async function addSongs() {
		const ids = [...selectedTracks];
		if (!ids.length || saving) return;
		saving = true;
		try {
			await api.post(`/api/v1/rankings/${rankingId}/songs`, { song_ids: ids });
			onAdded();
			onClose();
		} catch (e) {
			saving = false;
			fail('add songs', e, () => addSongs());
		}
	}

	let canAdd = $derived(
		(mode === 'song' && phase === 'results' && selectedTracks.size > 0) ||
		((phase === 'tracks' || phase === 'artist-songs') && selectedTracks.size > 0)
	);
	let canLoad = $derived(phase === 'results' && mode === 'album' && selectedItems.size > 0);
</script>

{#snippet missingNotice()}
	{#if missingAlbums}
		<p class="notice">{missingAlbums} album{missingAlbums > 1 ? 's' : ''} couldn't be loaded</p>
	{/if}
{/snippet}

<Modal title="Add songs" subtitle="· {rankingName}" width="680px" {onClose}>
		<div class="mode-tabs">
			{#each (['song', 'album', 'artist'] as Mode[]) as m (m)}
				<button class="mode-tab" class:active={mode === m} onclick={() => switchMode(m)}>
					{m}
				</button>
			{/each}
		</div>

		<div class="search-row">
			<IconSearch size={16} class="search-icon" />
			<input
				type="search"
				placeholder={placeholders[mode]}
				bind:this={searchInput}
				bind:value={query}
				oninput={onInput}
			/>
		</div>

		<div class="content">
			{#if phase === 'idle'}
				<p class="hint">search for a {mode} to import</p>

			{:else if phase === 'searching' || phase === 'loading'}
				<div class="spinner-row">
					<IconLoader2 size={18} class="spin" />
					<span>{phase === 'searching' ? 'searching…' : loadingMsg}</span>
				</div>

			{:else if phase === 'results' && mode === 'song'}
				<ul class="item-list">
					{#each songResults as track (track.id)}
						<li>
							<ImportItem
								imageUrl={track.album_art_url}
								name={track.title}
								sub={track.artist_name + (track.album_name ? ` · ${track.album_name}` : '')}
								{track}
								selected={selectedTracks.has(track.id)}
								onSelect={() => toggleTrack(track.id)}
							/>
						</li>
					{/each}
				</ul>

			{:else if phase === 'results' && mode === 'album'}
				<ul class="item-list">
					{#each albumResults as album (album.id)}
						<li>
							<ImportItem
								imageUrl={album.image_url}
								name={album.name}
								sub={album.artist_name}
								selected={selectedItems.has(album.id)}
								onSelect={() => toggleItem(album.id)}
							/>
						</li>
					{/each}
				</ul>

			{:else if phase === 'results' && mode === 'artist'}
				<ul class="item-list">
					{#each artistResults as artist (artist.id)}
						<li>
							<ImportItem
								imageUrl={artist.image_url}
								imageShape="round"
								name={artist.name}
								variant="navigate"
								onSelect={() => loadArtistSongs(artist.id)}
							/>
						</li>
					{/each}
				</ul>

			{:else if phase === 'artist-songs'}
				<div class="list-header">
					<button class="text-btn" onclick={backToResults}>← back</button>
					<button class="text-btn" onclick={() => (selectedTracks.size ? (selectedTracks = new Set()) : selectSuggested())}>
						{selectedTracks.size ? 'deselect all' : 'select suggested'}
					</button>
				</div>
				{@render missingNotice()}
				<ArtistSongs albums={artistAlbums} bind:selected={selectedTracks} />

			{:else if phase === 'tracks'}
				<div class="list-header">
					<button class="text-btn" onclick={backToResults}>← back</button>
					<button class="text-btn" onclick={toggleAllTracks}>
						{selectedTracks.size === tracks.length ? 'deselect all' : 'select all'}
					</button>
				</div>
				{@render missingNotice()}
				<ul class="item-list">
					{#each tracks as track (track.id)}
						<li>
							<ImportItem
								imageUrl={track.album_art_url}
								name={track.title}
								sub={track.artist_name + (track.album_name ? ` · ${track.album_name}` : '')}
								{track}
								selected={selectedTracks.has(track.id)}
								onSelect={() => toggleTrack(track.id)}
							/>
						</li>
					{/each}
				</ul>

			{:else if phase === 'no-results'}
				<p class="hint">no results for "{query}"</p>

			{:else if phase === 'error'}
				<div class="error-state">
					<p class="hint error">{errorMsg}</p>
					{#if errorRetryable}
							<button class="retry" onclick={() => retryAction?.()}>retry</button>
					{/if}
				</div>
			{/if}
		</div>

		<footer>
			<span class="count">
				{#if phase === 'artist-songs'}
					{selectedTracks.size} selected
				{:else if phase === 'tracks'}
					{selectedTracks.size} / {tracks.length} selected
				{:else if mode === 'song' && phase === 'results'}
					{selectedTracks.size > 0 ? `${selectedTracks.size} selected` : ''}
				{:else if phase === 'results' && selectedItems.size > 0}
					{selectedItems.size} selected
				{/if}
			</span>
			{#if canLoad}
				<button class="add-btn" onclick={loadTracks}>Load tracks →</button>
			{:else}
				<button class="add-btn" onclick={addSongs} disabled={!canAdd || saving}>
					{saving ? 'adding…' : selectedTracks.size > 0 ? `Add ${selectedTracks.size} songs` : 'Add songs'}
				</button>
			{/if}
		</footer>
</Modal>

<style>
	.mode-tabs {
		display: flex;
		border-bottom: var(--border);
		flex-shrink: 0;
	}

	.mode-tab {
		padding: 9px 20px;
		font-family: var(--font-ui);
		font-size: 11px;
		letter-spacing: 0.8px;
		text-transform: uppercase;
		border: none;
		border-bottom: 2px solid transparent;
		background: none;
		cursor: pointer;
		color: var(--text-muted);
		margin-bottom: -1px;
	}
	.mode-tab.active { color: var(--ink); border-bottom-color: var(--ink); }

	.search-row {
		display: flex;
		align-items: center;
		gap: 10px;
		padding: 12px 20px;
		border-bottom: var(--border);
		flex-shrink: 0;
		color: var(--text-muted);
	}

	.search-row input {
		flex: 1;
		border: none;
		background: none;
		font-family: var(--font-serif);
		font-size: 16px;
		color: var(--ink);
		outline: none;
	}

	.content { flex: 1; overflow-y: auto; padding: 12px 0; }

	.hint {
		font-family: var(--font-ui);
		font-size: 11px;
		color: var(--text-muted);
		text-align: center;
		padding: 40px 20px;
		letter-spacing: 0.3px;
	}
	.notice {
		font-family: var(--font-ui);
		font-size: 11px;
		color: var(--accent);
		padding: 8px 16px;
	}

	.hint.error { color: var(--accent); }
	/* the button is inline-block; without a centring parent it sat flush left
	   while the message above it was centred */
	.error-state {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: 12px;
		padding: 40px 20px;
	}
	.error-state .hint {
		padding: 0;
	}

	.retry {
		font-family: var(--font-ui);
		font-size: 12px;
		color: var(--ink);
		background: none;
		border: 1px solid var(--ink);
		border-radius: 6px;
		padding: 6px 14px;
		cursor: pointer;
	}
	.retry:hover { background: var(--surface-hover); }

	.spinner-row {
		display: flex;
		align-items: center;
		justify-content: center;
		gap: 10px;
		padding: 40px 20px;
		font-family: var(--font-ui);
		font-size: 11px;
		color: var(--text-muted);
	}

	:global(.spin) { animation: spin 1s linear infinite; }
	@keyframes spin { to { transform: rotate(360deg); } }

	ul { list-style: none; }
	.item-list { padding: 0 8px; }

	.list-header {
		display: flex;
		align-items: center;
		justify-content: space-between;
		padding: 4px 20px 10px;
	}

	.text-btn {
		background: none;
		border: none;
		font-family: var(--font-ui);
		font-size: 11px;
		color: var(--text-muted);
		cursor: pointer;
		letter-spacing: 0.3px;
		padding: 0;
	}
	.text-btn:hover { color: var(--ink); }

	footer {
		display: flex;
		align-items: center;
		justify-content: space-between;
		padding: 14px 20px;
		border-top: var(--border);
		flex-shrink: 0;
	}

	.count {
		font-family: var(--font-ui);
		font-size: 11px;
		color: var(--text-muted);
		letter-spacing: 0.3px;
	}

	.add-btn {
		background: var(--ink);
		color: var(--paper);
		border: var(--border);
		border-radius: 6px;
		padding: 9px 20px;
		font-family: var(--font-serif);
		font-size: 15px;
		cursor: pointer;
	}
	.add-btn:disabled { opacity: 0.35; cursor: not-allowed; }

</style>
