<script lang="ts" module>
	export interface ArtistTrack {
		id: number;
		title: string;
		artist_name: string;
		duration_ms: number;
		spotify_track_id: string;
		skip_reason: string | null;
	}

	export interface ArtistAlbum {
		id: string;
		name: string;
		image_url: string | null;
		tracks: ArtistTrack[];
	}
</script>

<script lang="ts">
	import ImportItem from './ImportItem.svelte';

	let { albums, selected = $bindable() }: { albums: ArtistAlbum[]; selected: Set<number> } = $props();

	let showSkipped = $state(false);

	function split(skipped: boolean) {
		return albums
			.map((a) => ({ ...a, tracks: a.tracks.filter((t) => !!t.skip_reason === skipped) }))
			.filter((a) => a.tracks.length);
	}

	let picked = $derived(split(false));
	let skipped = $derived(split(true));
	let skippedCount = $derived(skipped.reduce((sum, a) => sum + a.tracks.length, 0));

	function countSelected(album: ArtistAlbum) {
		return album.tracks.filter((t) => selected.has(t.id)).length;
	}

	function setSelected(ids: number[], on: boolean) {
		// eslint-disable-next-line svelte/prefer-svelte-reactivity
		const next = new Set(selected);
		for (const id of ids) {
			if (on) next.add(id);
			else next.delete(id);
		}
		selected = next;
	}
</script>

{#snippet group(album: ArtistAlbum)}
	{@const count = countSelected(album)}
	<li>
		<ImportItem
			imageUrl={album.image_url}
			name={album.name}
			sub="{count} of {album.tracks.length} selected"
			selected={count === album.tracks.length}
			onSelect={() => setSelected(album.tracks.map((t) => t.id), count === 0)}
		/>
		<ul class="tracks">
			{#each album.tracks as track (track.id)}
				<li>
					<ImportItem
						name={track.title}
						sub={track.skip_reason ?? undefined}
						{track}
						selected={selected.has(track.id)}
						onSelect={() => setSelected([track.id], !selected.has(track.id))}
					/>
				</li>
			{/each}
		</ul>
	</li>
{/snippet}

<ul class="albums">
	{#each picked as album (album.id)}
		{@render group(album)}
	{/each}
</ul>

{#if skippedCount}
	<button class="skipped-toggle" aria-expanded={showSkipped} onclick={() => (showSkipped = !showSkipped)}>
		{showSkipped ? 'hide' : 'show'} {skippedCount} left out
	</button>
	{#if showSkipped}
		<ul class="albums">
			{#each skipped as album (album.id)}
				{@render group(album)}
			{/each}
		</ul>
	{/if}
{/if}

<style>
	ul { list-style: none; }
	.albums { padding: 0 8px; }
	.albums > :global(li) { margin-bottom: 10px; }
	.tracks { padding-left: 50px; }

	.skipped-toggle {
		display: block;
		width: 100%;
		padding: 14px 20px;
		background: none;
		border: none;
		font-family: var(--font-ui);
		font-size: 11px;
		letter-spacing: 0.3px;
		color: var(--text-muted);
		cursor: pointer;
	}
	.skipped-toggle:hover { color: var(--ink); }
</style>
