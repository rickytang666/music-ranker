<script lang="ts">
  import { page } from "$app/stores";
  import { untrack } from "svelte";
  import {
    IconPlus,
    IconLoader2,
    IconShare,
    IconCheck,
    IconRotate,
    IconDots,
    IconArrowLeft,
    IconArrowRight,
    IconCornerDownLeft,
  } from "@tabler/icons-svelte";
  import { api, ApiError, describeError } from "$lib/api";
  import { rankings } from "$lib/stores/rankings.svelte";
  import { rerankStore, RERANK_PICKS } from "$lib/stores/signals.svelte";
  import type { BaseSong, RankedSong } from "$lib/types";
  import SongCard from "$lib/components/SongCard.svelte";
  import SongImportModal from "$lib/components/SongImportModal.svelte";
  import SpotifyLogo from "$lib/components/SpotifyLogo.svelte";
  import SpotifyExportModal from "$lib/components/SpotifyExportModal.svelte";
  import RankedList from "$lib/components/RankedList.svelte";
  import AlbumList from "$lib/components/AlbumList.svelte";
  import { albumKey, albumLabel } from "$lib/albums";
  import ConfidenceSlider from "$lib/components/ConfidenceSlider.svelte";
  import DangerConfirm from "$lib/components/DangerConfirm.svelte";

  interface Matchup {
    song_a: BaseSong;
    song_b: BaseSong;
  }

  const SKIP_BUFFER_SIZE = 9;

  let rankingId = $derived(parseInt($page.params.id ?? "0"));
  let ranking = $derived(rankings.list.find((r) => r.id === rankingId));

  let matchup = $state<Matchup | null>(null);
  let matchupPhase = $state<
    "loading" | "ready" | "picking" | "empty" | "error"
  >("loading");
  let confidence = $state(0.5);
  // a tie moves scores, so confirming a slider nobody touched must not save one
  let sliderMoved = $state(false);
  // the pick on screen did not save, so retry sends it again instead of loading a new pair
  let saveFailed = $state(false);
  let latestLoad = 0;
  let cardsAreaEl = $state<HTMLDivElement | null>(null);
  let rankedSongs = $state<RankedSong[]>([]);
  let shownPairs = $state<string[]>([]);
  // the song the pair on screen is re-ranking, null for a normal pair
  let rerankSongId = $state<number | null>(null);
  let nextRerank = $derived(rerankStore.current(rankingId));
  let finishedRerank = $derived(rerankStore.getFinished(rankingId));
  let importOpen = $state(false);
  let exportOpen = $state(false);
  let spotifyExportOpen = $state(false);

  let copyFeedback = $state(false);
  let mobileTab = $state<"match" | "ranking">("match");
  let panelView = $state<"songs" | "albums">("songs");
  let albumFilter = $state<string | null>(null);

  // a filter from one ranking is meaningless in another
  $effect(() => {
    void rankingId;
    untrack(() => (albumFilter = null));
  });

  // never gate the chip on a match: removing the last song of a filtered album
  // would hide the clear button and strand the panel with no way out
  let albumFilterLabel = $derived.by(() => {
    if (albumFilter === null) return null;
    const songInAlbum = rankedSongs.find((s) => albumKey(s) === albumFilter);
    return songInAlbum ? albumLabel(songInAlbum) : "this album";
  });

  let filterMatchesNothing = $derived(
    albumFilter !== null && !rankedSongs.some((s) => albumKey(s) === albumFilter),
  );

  async function fetchExportText(): Promise<string> {
    return api.getText(`/api/v1/rankings/${rankingId}/export`);
  }

  async function copyToClipboard() {
    const text = await fetchExportText();
    await navigator.clipboard.writeText(text);
    exportOpen = false;
    copyFeedback = true;
    setTimeout(() => (copyFeedback = false), 2000);
  }

  async function downloadTxt() {
    const text = await fetchExportText();
    const name = ranking?.name ?? "ranking";
    const blob = new Blob([text], { type: "text/plain" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `${name}.txt`;
    a.click();
    URL.revokeObjectURL(url);
    exportOpen = false;
  }

  $effect(() => {
    if (rankingId) {
      untrack(() => {
        matchup = null;
        rankedSongs = [];
        shownPairs = [];
        rerankSongId = null;
        loadNext();
        loadSongs();
      });
    }
  });

  async function fetchPair(id: number): Promise<{ pair: Matchup; rerankId: number | null }> {
    const skipPairs = shownPairs.length > 0 ? `?skip_pairs=${shownPairs.join(";")}` : "";

    for (let rerank; (rerank = rerankStore.current(id)); ) {
      const songId = rerank.song.id;
      try {
        const pair = await api.get<Matchup>(
          `/api/v1/rankings/${id}/matchups/rerank?song_id=${songId}&skip_ids=${rerank.opponentIds.join(",")}`,
        );
        return { pair, rerankId: songId };
      } catch (err: unknown) {
        // 422: every opponent was used, as in small lists. 404: the song is gone
        if (!(err instanceof ApiError) || ![404, 422].includes(err.status)) throw err;
        rerankStore.finish(id, songId);
      }
    }

    return {
      pair: await api.get<Matchup>(`/api/v1/rankings/${id}/matchups/next${skipPairs}`),
      rerankId: null,
    };
  }

  async function loadNext(skipped = false) {
    // a slow response must not replace a newer pair, or one from a ranking opened since
    const load = ++latestLoad;
    saveFailed = false;

    // picked re-rank pairs stay out to save buffer space; skipped ones left no matchup to discourage a repeat
    if (matchup && (skipped || rerankSongId === null)) {
      const pair = [matchup.song_a.id, matchup.song_b.id]
        .sort((a, b) => a - b)
        .join(",");
      shownPairs = [...shownPairs.slice(-SKIP_BUFFER_SIZE), pair];
    }

    matchupPhase = "loading";
    try {
      const { pair, rerankId } = await fetchPair(rankingId);
      if (load !== latestLoad) return;
      matchup = pair;
      rerankSongId = rerankId;
      confidence = 0.5;
      sliderMoved = false;
      matchupPhase = "ready";
    } catch (err: unknown) {
      if (load !== latestLoad) return;
      matchupPhase =
        err instanceof ApiError && err.status === 422 ? "empty" : "error";
    }
  }

  async function loadSongs() {
    const loadingFor = rankingId;
    try {
      const songs = await api.get<RankedSong[]>(
        `/api/v1/rankings/${loadingFor}/songs`,
      );
      if (rankingId === loadingFor) rankedSongs = songs;
    } catch {
      // non-critical — list just stays stale
    }
  }

  async function submitMatchup() {
    if (!matchup || (matchupPhase !== "ready" && !saveFailed)) return;
    saveFailed = false;
    matchupPhase = "picking";
    const pickedIn = rankingId;
    const rerank = rerankStore.find(pickedIn, rerankSongId);
    const opponentId = matchup.song_b.id;
    try {
      const winnerId =
        confidence <= 0.5 ? matchup.song_a.id : matchup.song_b.id;
      const normalizedConfidence =
        confidence <= 0.5 ? 1 - confidence : confidence;
      await api.post(`/api/v1/rankings/${pickedIn}/matchups`, {
        matchup: {
          winner_id: winnerId,
          song_a_id: matchup.song_a.id,
          song_b_id: matchup.song_b.id,
          confidence: normalizedConfidence,
          // only the first pick resets the song, so a re-rank with no picks changes nothing
          rerank_song_id: rerank?.picksLeft === RERANK_PICKS ? rerank.song.id : undefined,
        },
      });
      // a re-rank cancelled and restarted during the save is a new round, which this pick is not part of
      if (rerank && rerankStore.find(pickedIn, rerank.song.id) === rerank)
        rerankStore.recordPick(pickedIn, rerank.song.id, opponentId);
      if (rankingId !== pickedIn) return;
      await Promise.all([loadNext(), loadSongs()]);
    } catch (err: unknown) {
      if (rankingId !== pickedIn) return;
      matchupPhase = "error";
      // a song removed in another tab fails every time, so retry moves on to a new pair
      saveFailed = describeError(err).retryable;
    }
  }

  function confirmSlider() {
    if (sliderMoved) submitMatchup();
  }

  function skipMatchup() {
    if (!matchup || matchupPhase !== "ready") return;
    if (rerankSongId !== null) rerankStore.useOpponent(rankingId, rerankSongId, matchup.song_b.id);
    loadNext(true);
  }

  function positionToConfidence(clientX: number, rect: DOMRect): number {
    const raw = (clientX - rect.left) / rect.width;
    return Math.round(Math.max(0, Math.min(1, raw)) * 100) / 100;
  }

  function onPointerMove(e: PointerEvent) {
    // mousemove would not do: browsers fake one on every tap, which moved the slider under the confirm button
    if (e.pointerType !== "mouse") return;
    if (matchupPhase !== "ready" || !cardsAreaEl) return;
    confidence = positionToConfidence(
      e.clientX,
      cardsAreaEl.getBoundingClientRect(),
    );
    sliderMoved = true;
  }

  function updateConfidenceFromTouch(e: TouchEvent) {
    if (matchupPhase !== "ready" || !cardsAreaEl) return;
    confidence = positionToConfidence(
      e.touches[0].clientX,
      cardsAreaEl.getBoundingClientRect(),
    );
    sliderMoved = true;
  }

  async function onSongsAdded() {
    shownPairs = [];
    await Promise.all([loadNext(), loadSongs()]);
  }

  let dangerMenuOpen = $state(false);
  let resetConfirmOpen = $state(false);
  let pendingRemoval = $state<RankedSong | null>(null);

  // each matchup increments the count on both of its songs
  let matchupTotal = $derived(
    Math.round(rankedSongs.reduce((n, s) => n + s.matchup_count, 0) / 2),
  );

  async function resetRanking() {
    const resetIn = rankingId;
    await api.post(`/api/v1/rankings/${resetIn}/reset`, {});
    rerankStore.clear(resetIn);
    if (rankingId !== resetIn) return;
    shownPairs = [];
    await Promise.all([loadNext(), loadSongs()]);
  }

  // errors propagate so the confirmation dialog can stay open and report them
  async function removeSong(songId: number) {
    const removedFrom = rankingId;
    await api.delete(`/api/v1/rankings/${removedFrom}/songs/${songId}`);
    rerankStore.removeSong(removedFrom, songId);
    if (rankingId !== removedFrom) return;
    rankedSongs = rankedSongs.filter((s) => s.id !== songId);
    loadNext();
  }

  // every overlay must be listed: window.confirm used to block these keystrokes,
  // in-page dialogs do not, and a stray Enter would record a real matchup behind them
  let overlayOpen = $derived(
    importOpen ||
      exportOpen ||
      spotifyExportOpen ||
      dangerMenuOpen ||
      resetConfirmOpen ||
      pendingRemoval !== null,
  );

  function pickByKey(e: KeyboardEvent, value: number) {
    // a held key repeats, and would save a pick for every pair that loads
    if (e.repeat) return;
    confidence = value;
    submitMatchup();
  }

  // :focus-visible cannot tell tab from click here, since any key press turns it on
  let tabbedToFocus = false;

  function onKeydown(e: KeyboardEvent) {
    if (e.key === "Tab") tabbedToFocus = true;
    if (overlayOpen) return;
    if ((e.metaKey || e.ctrlKey) && e.key === "k") {
      e.preventDefault();
      importOpen = true;
      return;
    }
    const tag = document.activeElement?.tagName;
    if (tag === "INPUT" || tag === "TEXTAREA") return;
    if (!matchup || matchupPhase !== "ready") return;
    if (e.key === "ArrowLeft") {
      e.preventDefault();
      pickByKey(e, 0);
    }
    if (e.key === "ArrowRight") {
      e.preventDefault();
      pickByKey(e, 1);
    }
    if (e.key === "Enter") {
      if (tabbedToFocus && document.activeElement?.matches("button, a")) return;
      e.preventDefault();
      confirmSlider();
    }
    // no repeat: a held key would skip pair after pair
    if (e.key.toLowerCase() === "s" && !e.repeat && !e.metaKey && !e.ctrlKey) {
      e.preventDefault();
      skipMatchup();
    }
    if (e.key === "t" || e.key === "T") {
      e.preventDefault();
      pickByKey(e, 0.5);
    }
  }
</script>

<svelte:window
  onkeydown={onKeydown}
  onpointermove={onPointerMove}
  onpointerdown={() => (tabbedToFocus = false)}
/>

<div class="mobile-tabs">
  <button
    class="mobile-tab"
    class:active={mobileTab === "match"}
    onclick={() => (mobileTab = "match")}>Match</button
  >
  <button
    class="mobile-tab"
    class:active={mobileTab === "ranking"}
    onclick={() => {
      mobileTab = "ranking";
      exportOpen = false;
    }}>Ranking</button
  >
</div>

<!-- center: matchup -->
<div class="center" class:mobile-hidden={mobileTab !== "match"}>
  {#if ranking}
    <div class="matchup-header">
      <p class="label">which do you prefer?</p>
      <p class="ranking-name">{ranking.name}</p>
      {#if nextRerank}
        <p class="rerank-note">
          <span class="rerank-title">{rerankSongId === nextRerank.song.id ? "re-ranking" : "next: re-rank"} {nextRerank.song.title}</span>
          <span>{nextRerank.picksLeft} {nextRerank.picksLeft === 1 ? "pick" : "picks"} left</span>
        </p>
      {/if}
      {#if finishedRerank}
        <div class="rerank-note">
          <span class="rerank-title">re-ranked {finishedRerank.title}</span>
          <button onclick={() => rerankStore.keepGoing(rankingId)}>keep going</button>
          <button onclick={() => rerankStore.dismissFinished(rankingId)}>done</button>
        </div>
      {/if}
    </div>
  {/if}

  <div
    class="cards-area"
    role="region"
    bind:this={cardsAreaEl}
    ontouchstart={updateConfidenceFromTouch}
    ontouchmove={updateConfidenceFromTouch}
  >
    {#if matchupPhase === "loading" || matchupPhase === "picking"}
      <div class="state-msg">
        <IconLoader2 size={24} class="spin" />
      </div>
    {:else if matchupPhase === "empty"}
      <div class="state-msg">
        <p class="state-title">not enough songs</p>
        <p class="state-sub">add at least 2 songs using the + button</p>
      </div>
    {:else if matchupPhase === "error"}
      <div class="state-msg">
        <p class="state-title">{saveFailed ? "your pick didn't save" : "something went wrong"}</p>
        <button
          class="retry-btn"
          onclick={(e) => {
            e.stopPropagation();
            if (saveFailed) submitMatchup();
            else loadNext();
          }}>retry</button
        >
      </div>
    {:else if matchup}
      <div class="cards-row">
        <SongCard
          song={matchup.song_a}
          tilt={-1.2}
          disabled={false}
          reranking={rerankSongId === matchup.song_a.id &&
            rerankStore.find(rankingId, rerankSongId) !== undefined}
          onCancelRerank={() => rerankStore.cancel(rankingId, matchup!.song_a.id)}
        />
        <SongCard
          song={matchup.song_b}
          tilt={1.2}
          disabled={false}
        />
      </div>
      <ConfidenceSlider {confidence} />
    {/if}
  </div>

  {#if matchupPhase === "ready"}
    <div class="controls">
      <div class="hotkeys">
        <div class="hotkey">
          <kbd><IconArrowLeft size={12} /></kbd><span>A wins</span>
        </div>
        <div class="hotkey">
          <kbd><IconArrowRight size={12} /></kbd><span>B wins</span>
        </div>
        <div class="hotkey" class:locked={!sliderMoved}>
          <kbd><IconCornerDownLeft size={12} /></kbd><span>confirm</span>
        </div>
        <div class="hotkey"><kbd>T</kbd><span>tie</span></div>
        <div class="hotkey"><kbd>S</kbd><span>skip</span></div>
      </div>
      <div class="mobile-btns">
        <div class="mobile-row">
          <button
            class="mob-btn"
            onclick={() => {
              confidence = 0;
              submitMatchup();
            }}><IconArrowLeft size={14} /> A</button
          >
          <button
            class="mob-btn"
            onclick={() => {
              confidence = 0.5;
              submitMatchup();
            }}>tie</button
          >
          <button
            class="mob-btn"
            onclick={() => {
              confidence = 1;
              submitMatchup();
            }}>B <IconArrowRight size={14} /></button
          >
        </div>
        <div class="mobile-row">
          <button class="mob-btn" onclick={skipMatchup}>skip</button>
          <button
            class="mob-confirm-btn"
            disabled={!sliderMoved}
            onclick={confirmSlider}>confirm</button
          >
        </div>
      </div>
    </div>
  {/if}
</div>

<!-- right: ranked list -->
<aside class="right-panel" class:mobile-hidden={mobileTab !== "ranking"}>
  <div class="panel-header">
    <div class="panel-title">
      <div class="view-toggle">
        <button
          class="view-btn"
          class:active={panelView === "songs"}
          onclick={() => (panelView = "songs")}>Songs</button
        >
        <button
          class="view-btn"
          class:active={panelView === "albums"}
          onclick={() => (panelView = "albums")}>Albums</button
        >
      </div>
      {#if rankedSongs.length > 0}
        <span class="song-count">{rankedSongs.length} {rankedSongs.length === 1 ? "song" : "songs"}</span>
      {/if}
    </div>
    <div class="panel-actions">
      {#if rankedSongs.length > 0}
        <div class="export-wrap">
          <button
            class="icon-btn"
            class:active={copyFeedback}
            onclick={() => (exportOpen = !exportOpen)}
            title="Export"
          >
            {#if copyFeedback}
              <IconCheck size={14} />
            {:else}
              <IconShare size={14} />
            {/if}
          </button>
          {#if exportOpen}
            <!-- svelte-ignore a11y_click_events_have_key_events -->
            <!-- svelte-ignore a11y_no_static_element_interactions -->
            <div
              class="export-overlay"
              onclick={() => (exportOpen = false)}
            ></div>
            <div class="export-menu">
              <button class="export-item" onclick={copyToClipboard}
                >Copy to clipboard</button
              >
              <button class="export-item" onclick={downloadTxt}
                >Download .txt</button
              >
            </div>
          {/if}
        </div>
        <button
          class="icon-btn spotify-btn"
          onclick={() => (spotifyExportOpen = true)}
          title="Export to Spotify"
        >
          <SpotifyLogo size={14} />
        </button>
        <div class="danger-wrap">
          <button
            class="icon-btn danger-trigger"
            onclick={() => (dangerMenuOpen = !dangerMenuOpen)}
            title="More actions"
          >
            <IconDots size={14} />
          </button>
          {#if dangerMenuOpen}
            <!-- svelte-ignore a11y_click_events_have_key_events -->
            <!-- svelte-ignore a11y_no_static_element_interactions -->
            <div class="menu-scrim" onclick={() => (dangerMenuOpen = false)}></div>
            <div class="danger-menu">
              <button
                class="danger-item"
                onclick={() => {
                  dangerMenuOpen = false;
                  resetConfirmOpen = true;
                }}
              >
                <IconRotate size={14} />
                Reset ranking
              </button>
            </div>
          {/if}
        </div>
      {/if}
      <button
        class="icon-btn"
        onclick={() => (importOpen = true)}
        title="Add songs"
      >
        <IconPlus size={14} />
      </button>
    </div>
  </div>

  {#if rankedSongs.length === 0}
    <div class="empty-list">
      <p>add songs to start ranking</p>
    </div>
  {:else if panelView === "songs"}
    {#if albumFilterLabel}
      <div class="filter-bar">
        <span class="filter-chip">
          {albumFilterLabel}
          <button
            class="filter-clear"
            onclick={() => (albumFilter = null)}
            aria-label="Clear album filter">clear</button
          >
        </span>
      </div>
    {/if}
    {#if filterMatchesNothing}
      <div class="empty-list">
        <p>no songs left in this album</p>
      </div>
    {/if}
    <RankedList
      {rankingId}
      songs={rankedSongs}
      onRemove={(id) => (pendingRemoval = rankedSongs.find((s) => s.id === id) ?? null)}
      {albumFilter}
    />
  {:else}
    <AlbumList
      songs={rankedSongs}
      onSelect={(key) => {
        albumFilter = key;
        panelView = "songs";
      }}
    />
  {/if}
</aside>

{#if resetConfirmOpen && ranking}
  <DangerConfirm
    title="Reset this ranking?"
    body={`This permanently erases ${matchupTotal.toLocaleString()} ${matchupTotal === 1 ? "matchup" : "matchups"} across ${rankedSongs.length} ${rankedSongs.length === 1 ? "song" : "songs"} and returns every score to its starting value. The songs stay, your comparisons do not. This cannot be undone.`}
    confirmLabel="reset ranking"
    confirmPhrase={ranking.name}
    onConfirm={resetRanking}
    onClose={() => (resetConfirmOpen = false)}
  />
{/if}

{#if pendingRemoval}
  <DangerConfirm
    title="Remove this song?"
    body={`"${pendingRemoval.title}" will be removed from this ranking along with its score and ${pendingRemoval.matchup_count} ${pendingRemoval.matchup_count === 1 ? "comparison" : "comparisons"}. You can add it back later, but its history will not return.`}
    confirmLabel="remove song"
    onConfirm={() => removeSong(pendingRemoval!.id)}
    onClose={() => (pendingRemoval = null)}
  />
{/if}

{#if importOpen && ranking}
  <SongImportModal
    {rankingId}
    rankingName={ranking.name}
    onClose={() => (importOpen = false)}
    onAdded={onSongsAdded}
  />
{/if}

{#if spotifyExportOpen && ranking}
  <SpotifyExportModal
    {rankingId}
    rankingName={ranking.name}
    spotifyPlaylistId={ranking.spotify_playlist_id ?? null}
    lastExportCount={ranking.spotify_last_export_count ?? null}
    syncCount={ranking.spotify_sync_count ?? null}
    syncError={ranking.spotify_sync_error}
    {rankedSongs}
    onClose={() => (spotifyExportOpen = false)}
    onExported={(playlistId, exportedCount) =>
      rankings.update({
        ...ranking,
        spotify_playlist_id: playlistId,
        spotify_last_export_count: exportedCount,
        spotify_sync_error: false,
      })}
    onSyncUpdated={(newSyncCount) =>
      rankings.update({ ...ranking, spotify_sync_count: newSyncCount })}
  />
{/if}

<style>
  :global(.spin) {
    animation: spin 1s linear infinite;
  }
  @keyframes spin {
    to {
      transform: rotate(360deg);
    }
  }

  .center {
    flex: 1;
    border-right: var(--border);
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    padding: 40px 56px;
    gap: 32px;
    overflow: hidden;
  }

  .matchup-header {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 6px;
    flex-shrink: 0;
  }

  .label {
    font-family: var(--font-ui);
    font-size: 10px;
    letter-spacing: 1px;
    text-transform: uppercase;
    color: var(--text-muted);
  }

  .ranking-name {
    font-family: var(--font-serif);
    font-size: 28px;
  }

  .rerank-note {
    display: flex;
    align-items: center;
    gap: 10px;
    max-width: 100%;
    box-sizing: border-box;
    font-family: var(--font-ui);
    font-size: 9.5px;
    letter-spacing: 0.8px;
    text-transform: uppercase;
    color: var(--warning);
    background: var(--warning-soft);
    border: 1px solid var(--warning-edge);
    border-radius: 20px;
    padding: 3px 10px;
  }
  .rerank-title {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    max-width: 260px;
  }
  .rerank-note > :not(.rerank-title) {
    flex-shrink: 0;
  }
  .rerank-note button {
    background: none;
    border: none;
    padding: 4px 2px;
    font: inherit;
    letter-spacing: inherit;
    text-transform: inherit;
    color: inherit;
    text-decoration: underline;
    cursor: pointer;
  }

  .cards-area {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 40px;
    flex: 1;
    min-height: 0;
    touch-action: none;
  }

  .cards-row {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 72px;
  }

  .state-msg {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 12px;
    color: var(--text-muted);
  }

  .state-title {
    font-family: var(--font-serif);
    font-size: 20px;
    color: var(--ink);
  }

  .state-sub {
    font-family: var(--font-ui);
    font-size: 11px;
    color: var(--text-muted);
    letter-spacing: 0.3px;
  }

  .retry-btn {
    background: none;
    border: var(--border);
    border-radius: 6px;
    padding: 8px 18px;
    font-family: var(--font-ui);
    font-size: 11px;
    letter-spacing: 0.3px;
    cursor: pointer;
    color: var(--ink);
  }

  .controls {
    display: flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
    padding-bottom: 8px;
    width: 100%;
    padding-inline: 16px;
    box-sizing: border-box;
  }

  .hotkeys {
    display: flex;
    align-items: center;
    gap: 20px;
  }

  .hotkey {
    display: flex;
    align-items: center;
    gap: 6px;
    font-family: var(--font-mono);
    font-size: 10px;
    color: var(--text-muted);
    letter-spacing: 0.3px;
  }

  kbd {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    min-width: 24px;
    height: 22px;
    padding: 0 5px;
    border: 1.5px solid var(--line-strong);
    border-bottom-width: 3px;
    border-radius: 4px;
    font-family: var(--font-mono);
    font-size: 11px;
    color: var(--ink);
    background: var(--paper);
    line-height: 1;
  }

  .mobile-btns {
    display: none;
  }

  .mobile-row {
    display: flex;
    gap: 8px;
    width: 100%;
  }

  .mob-btn {
    flex: 1;
    padding: 10px 0;
    border: var(--border);
    border-radius: 6px;
    background: none;
    font-family: var(--font-ui);
    font-size: 12px;
    color: var(--ink);
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 4px;
  }

  .mob-btn:active {
    background: var(--surface-hover);
  }

  .hotkey.locked {
    opacity: 0.4;
  }

  .mob-confirm-btn {
    flex: 2;
    padding: 11px 0;
    border: var(--border);
    border-radius: 6px;
    background: var(--ink);
    color: var(--paper);
    font-family: var(--font-ui);
    font-size: 12px;
    cursor: pointer;
  }

  .mob-confirm-btn:disabled {
    opacity: 0.4;
    cursor: default;
  }

  .mob-confirm-btn:active {
    background: var(--ink-pressed);
  }

  .right-panel {
    width: 400px;
    flex-shrink: 0;
    display: flex;
    flex-direction: column;
    background: var(--paper);
    overflow: hidden;
  }

  .panel-header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 18px 18px 14px;
    border-bottom: var(--border);
    flex-shrink: 0;
  }

  .panel-title {
    display: flex;
    align-items: center;
    gap: 8px;
  }

  .view-toggle {
    display: flex;
    gap: 2px;
    background: var(--surface-hover);
    border-radius: 6px;
    padding: 2px;
  }

  .view-btn {
    background: none;
    border: none;
    border-radius: 4px;
    padding: 4px 10px;
    font-family: var(--font-ui);
    font-size: 10px;
    letter-spacing: 0.5px;
    text-transform: uppercase;
    cursor: pointer;
    color: var(--text-muted);
    transition:
      background 0.1s,
      color 0.1s;
  }
  .view-btn.active {
    background: var(--paper);
    color: var(--ink);
    box-shadow: 0 1px 2px var(--shadow);
  }

  .song-count {
    font-family: var(--font-ui);
    font-size: 10px;
    white-space: nowrap;
    color: var(--text-muted);
    letter-spacing: 0.5px;
    text-transform: uppercase;
  }

  .panel-actions {
    display: flex;
    align-items: center;
    gap: 6px;
  }

  .icon-btn {
    background: none;
    border: var(--border);
    border-radius: 4px;
    width: 26px;
    height: 26px;
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
    color: var(--ink);
    flex-shrink: 0;
  }
  .icon-btn.active {
    background: var(--ink);
    color: var(--paper);
  }
  .spotify-btn {
    color: var(--spotify);
    border-color: var(--spotify);
  }
  .spotify-btn:hover {
    background: var(--spotify);
    color: var(--paper);
  }

  .export-wrap {
    position: relative;
  }

  .export-overlay {
    position: fixed;
    inset: 0;
    z-index: 9;
  }

  /* reset sits behind its own trigger so it is never one misclick from add-songs or export */
  .danger-wrap {
    position: relative;
    display: flex;
  }
  .menu-scrim {
    position: fixed;
    inset: 0;
    z-index: 9;
  }
  .danger-menu {
    position: absolute;
    right: 0;
    top: calc(100% + 6px);
    background: var(--paper);
    border: 1.5px solid var(--danger);
    border-radius: 6px;
    padding: 4px;
    min-width: 170px;
    box-shadow: 3px 3px 0 0 var(--danger-edge);
    z-index: 10;
  }
  .danger-item {
    display: flex;
    align-items: center;
    gap: 8px;
    width: 100%;
    text-align: left;
    background: none;
    border: none;
    border-radius: 4px;
    padding: 8px 12px;
    font-family: var(--font-serif);
    font-size: 14px;
    color: var(--danger);
    cursor: pointer;
  }
  .danger-item:hover {
    background: var(--danger-soft);
  }
  .danger-trigger:hover {
    color: var(--danger);
    border-color: var(--danger);
  }

  .export-menu {
    position: absolute;
    right: 0;
    top: calc(100% + 6px);
    background: var(--paper);
    border: var(--border);
    border-radius: 6px;
    padding: 4px;
    min-width: 160px;
    box-shadow: 3px 3px 0 0 var(--shadow-soft);
    z-index: 10;
  }

  .export-item {
    display: block;
    width: 100%;
    text-align: left;
    background: none;
    border: none;
    border-radius: 4px;
    padding: 8px 12px;
    font-family: var(--font-serif);
    font-size: 14px;
    color: var(--ink);
    cursor: pointer;
  }
  .export-item:hover {
    background: var(--surface-hover);
  }

  .filter-bar {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 8px 12px;
    border-bottom: 1px solid var(--line-soft);
    flex-shrink: 0;
  }
  .filter-chip {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    max-width: 100%;
    min-width: 0;
    padding: 4px 6px 4px 10px;
    border: 1.5px solid var(--ink);
    border-radius: 999px;
    font-family: var(--font-ui);
    font-size: 12px;
    color: var(--ink);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  /* padding sized so the tap target clears the 24px WCAG 2.5.8 minimum */
  .filter-clear {
    flex-shrink: 0;
    border: none;
    background: var(--ink);
    color: var(--paper);
    border-radius: 999px;
    padding: 0 10px;
    min-height: 24px;
    display: inline-flex;
    align-items: center;
    line-height: 1;
    font-family: var(--font-ui);
    font-size: 10px;
    letter-spacing: 0.3px;
    cursor: pointer;
  }
  .filter-clear:hover {
    background: var(--danger);
  }

  .empty-list {
    flex: 1;
    display: flex;
    align-items: center;
    justify-content: center;
    border: 1.5px dashed var(--text-muted);
    border-radius: 6px;
    margin: 16px;
    font-family: var(--font-ui);
    font-size: 11px;
    color: var(--text-muted);
    letter-spacing: 0.3px;
    text-align: center;
    padding: 24px;
  }

  .mobile-tabs {
    display: none;
  }

  /* tablet: two panels, compact, sidebar in drawer */
  @media (min-width: 769px) and (max-width: 1199px) {
    .right-panel {
      width: 340px;
    }
    .center {
      padding: 32px 28px;
      gap: 24px;
    }
    .cards-row {
      gap: 40px;
    }
    /* remove flex:1 so justify-content:center on .center centers the whole block */
    .cards-area {
      flex: none;
      gap: 24px;
      min-height: 200px;
    }
    .ranking-name {
      font-size: 22px;
    }
    .hotkeys {
      display: none;
    }
    .mobile-btns {
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 8px;
      width: 100%;
      max-width: 420px;
    }
  }

  /* mobile: tab-based single panel */
  @media (max-width: 768px) {
    .mobile-hidden {
      display: none !important;
    }

    .mobile-tabs {
      display: flex;
      border-bottom: var(--border);
      flex-shrink: 0;
    }
    .mobile-tab {
      flex: 1;
      padding: 10px;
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
    .mobile-tab.active {
      color: var(--ink);
      border-bottom-color: var(--ink);
    }

    .center {
      padding: 12px 12px;
      border-right: none;
      gap: 12px;
    }
    .ranking-name {
      font-size: 18px;
    }
    .cards-area {
      gap: 12px;
    }
    .cards-row {
      gap: 32px;
    }
    .hotkeys {
      display: none;
    }

    .mobile-btns {
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 8px;
      width: 100%;
    }

    .right-panel {
      width: 100%;
      flex: 1;
    }
  }
</style>
