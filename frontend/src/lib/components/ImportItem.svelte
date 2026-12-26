<script lang="ts">
	import { IconCheck, IconExternalLink } from '@tabler/icons-svelte';
	import AlbumArt from './AlbumArt.svelte';

	let { imageUrl, imageShape = 'square', name, sub, track, variant = 'check', selected = false, onSelect }: {
		imageUrl?: string | null;
		imageShape?: 'square' | 'round';
		name: string;
		sub?: string;
		track?: { spotify_track_id: string; duration_ms: number };
		variant?: 'check' | 'navigate';
		selected?: boolean;
		onSelect: () => void;
	} = $props();

	function formatLength(ms: number) {
		const seconds = Math.floor(ms / 1000);
		return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
	}
</script>

<div class="item">
	<button class="item-row" class:selected={variant === 'check' && selected} onclick={onSelect}>
		{#if imageUrl !== undefined}
			<AlbumArt src={imageUrl} alt={name} size={38} shape={imageShape} />
		{/if}
		<div class="item-info">
			<span class="item-name">{name}</span>
			{#if sub}<span class="item-sub">{sub}</span>{/if}
		</div>
		{#if track}<span class="item-length">{formatLength(track.duration_ms)}</span>{/if}
		{#if variant === 'check'}
			<div class="check" class:visible={selected}><IconCheck size={12} /></div>
		{:else}
			<span class="item-nav">→</span>
		{/if}
	</button>
	<!-- a link can't sit inside a button -->
	{#if track}
		<a
			class="item-link"
			href="https://open.spotify.com/track/{track.spotify_track_id}"
			target="_blank"
			rel="noopener noreferrer"
			aria-label="open {name} in spotify"
		>
			<IconExternalLink size={14} />
		</a>
	{/if}
</div>

<style>
	.item-row {
		display: flex;
		align-items: center;
		gap: 12px;
		width: 100%;
		padding: 8px 12px;
		background: none;
		border: none;
		border-radius: 6px;
		cursor: pointer;
		text-align: left;
		color: var(--ink);
	}
	.item-row:hover { background: var(--wash); }
	.item-row.selected { background: var(--surface-hover); }

	.item-info {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 3px;
		min-width: 0;
	}

	.item-name {
		font-family: var(--font-serif);
		font-size: 15px;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}

	.item-sub {
		font-family: var(--font-ui);
		font-size: 10px;
		color: var(--text-muted);
		letter-spacing: 0.3px;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}

	.item-length {
		font-family: var(--font-ui);
		font-size: 11px;
		font-variant-numeric: tabular-nums;
		color: var(--text-muted);
		flex-shrink: 0;
		/* room for the link */
		margin-right: 28px;
	}

	.item { position: relative; }
	.item-link {
		position: absolute;
		top: 0;
		bottom: 0;
		right: 36px;
		width: 36px;
		display: flex;
		align-items: center;
		justify-content: center;
		color: var(--text-muted);
	}
	.item-link:hover { color: var(--ink); }

	.item-nav {
		font-family: var(--font-ui);
		font-size: 14px;
		color: var(--text-muted);
		flex-shrink: 0;
	}

	.check {
		width: 20px;
		height: 20px;
		border: var(--border);
		border-radius: 4px;
		display: flex;
		align-items: center;
		justify-content: center;
		flex-shrink: 0;
		opacity: 0;
	}
	.check.visible {
		background: var(--ink);
		color: var(--paper);
		opacity: 1;
	}
</style>
