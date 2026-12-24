<script lang="ts">
  import { goto } from "$app/navigation";
  import DangerConfirm from "$lib/components/DangerConfirm.svelte";
  import {
    IconChevronLeft,
    IconChevronRight,
    IconPlus,
    IconCheck,
    IconX,
    IconPencil,
    IconTrash,
    IconLogout,
    IconRefresh,
    IconDeviceDesktop,
    IconSun,
    IconMoon,
  } from "@tabler/icons-svelte";
  import { onMount } from "svelte";
  import { api } from "$lib/api";
  import { auth } from "$lib/stores/auth.svelte";
  import { theme, type ThemeChoice } from "$lib/stores/theme.svelte";
  import { rankings, type Ranking } from "$lib/stores/rankings.svelte";

  let {
    activeId,
    drawerOpen = false,
  }: { activeId?: number; drawerOpen?: boolean } = $props();

  let collapsed = $state(false);
  let isMobile = $state(false);
  // mobile always renders expanded (drawer), so collapse only applies on desktop
  let isCollapsedView = $derived(collapsed && !isMobile);

  onMount(() => {
    const mq = window.matchMedia("(max-width: 640px)");
    isMobile = mq.matches;
    const handleMediaQueryChange = (e: MediaQueryListEvent) => {
      isMobile = e.matches;
    };
    mq.addEventListener("change", handleMediaQueryChange);
    return () => mq.removeEventListener("change", handleMediaQueryChange);
  });

  const themeOptions: { value: ThemeChoice; label: string; Icon: typeof IconSun }[] = [
    { value: "system", label: "System theme", Icon: IconDeviceDesktop },
    { value: "light", label: "Light theme", Icon: IconSun },
    { value: "dark", label: "Dark theme", Icon: IconMoon },
  ];
  let themeIndex = $derived(themeOptions.findIndex((o) => o.value === theme.choice));
  let currentTheme = $derived(themeOptions[themeIndex]);

  function cycleTheme() {
    theme.set(themeOptions[(themeIndex + 1) % themeOptions.length].value);
  }

  let creating = $state(false);
  let newName = $state("");
  let saving = $state(false);
  let renamingId = $state<number | null>(null);
  let renameValue = $state("");

  function firstGlyph(name: string) {
    const first = Array.from(name.trim())[0] ?? "";
    return /[a-z]/i.test(first) ? first.toUpperCase() : first;
  }

  async function createRanking() {
    if (!newName.trim()) return;
    saving = true;
    try {
      const ranking = await api.post<Ranking>("/api/v1/rankings", {
        ranking: { name: newName.trim() },
      });
      rankings.add(ranking);
      newName = "";
      creating = false;
      goto(`/rankings/${ranking.id}`);
    } finally {
      saving = false;
    }
  }

  function cancelCreate() {
    newName = "";
    creating = false;
  }

  function startRename(ranking: Ranking) {
    renamingId = ranking.id;
    renameValue = ranking.name;
  }

  function cancelRename() {
    renamingId = null;
    renameValue = "";
  }

  async function submitRename() {
    if (!renameValue.trim() || !renamingId) return;
    try {
      const updated = await api.patch<Ranking>(
        `/api/v1/rankings/${renamingId}`,
        {
          ranking: { name: renameValue.trim() },
        },
      );
      rankings.update(updated);
      renamingId = null;
    } catch {
      // keep editing on error
    }
  }

  async function logout() {
    await api.delete("/api/v1/auth/logout").catch(() => {});
    auth.clear();
    goto("/login");
  }

  let pendingDelete = $state<Ranking | null>(null);

  let accountName = $derived(
    auth.user
      ? auth.user.display_name?.trim() || "your account"
      : auth.userFailed
        ? "account unavailable"
        : "loading…",
  );
  // the avatar is only captured at sign-in, so initials are the normal case, not a fallback for errors
  let initials = $derived(
    accountName
      .split(/\s+/)
      .slice(0, 2)
      .map((word) => [...word][0] ?? "")
      .join("")
      .toUpperCase(),
  );
  let avatarFailed = $state(false);

  // autofocus does not fire on nodes mounted after load, so both inputs focus via effects below
  let renameInput = $state<HTMLInputElement | null>(null);
  let newNameInput = $state<HTMLInputElement | null>(null);

  $effect(() => {
    renameInput?.focus();
  });
  $effect(() => {
    newNameInput?.focus();
  });

  // errors propagate so the confirmation dialog can stay open and report them
  async function deleteRanking(ranking: Ranking) {
    await api.delete(`/api/v1/rankings/${ranking.id}`);
    rankings.remove(ranking.id);
    if (activeId === ranking.id) goto("/");
  }
</script>

<aside
  class="sidebar"
  class:collapsed={isCollapsedView}
  class:drawer-open={drawerOpen}
>
  <div class="header">
    {#if !collapsed}
      <span class="label">Rankings</span>
    {/if}
    <button
      class="icon-btn"
      onclick={() => (collapsed = !collapsed)}
      title={collapsed ? "Expand" : "Collapse"}
    >
      {#if isCollapsedView}
        <IconChevronRight size={16} />
      {:else}
        <IconChevronLeft size={16} />
      {/if}
    </button>
  </div>

  <nav class="tabs">
    {#each rankings.list as ranking (ranking.id)}
      {#if isCollapsedView}
        <a
          class="glyph-tab"
          class:active={ranking.id === activeId}
          href="/rankings/{ranking.id}"
          title={ranking.name}
        >
          {firstGlyph(ranking.name)}
        </a>
      {:else if renamingId === ranking.id}
        <div class="tab-row rename-row">
          <input
            bind:this={renameInput}
            class="rename-input"
            bind:value={renameValue}
            onkeydown={(e) => {
              if (e.key === "Enter") submitRename();
              if (e.key === "Escape") cancelRename();
            }}
          />
          <button
            class="icon-btn"
            onclick={submitRename}
            disabled={!renameValue.trim()}
          >
            <IconCheck size={13} />
          </button>
          <button class="icon-btn" onclick={cancelRename}>
            <IconX size={13} />
          </button>
        </div>
      {:else}
        <div class="tab-row" class:active={ranking.id === activeId}>
          <a class="tab-link" href="/rankings/{ranking.id}">{ranking.name}</a>
          {#if ranking.spotify_sync_count !== null}
            <span
              class="sync-dot"
              class:error={ranking.spotify_sync_error}
              title={ranking.spotify_sync_error
                ? "auto-sync paused"
                : "auto-sync on"}
            >
              <IconRefresh size={10} />
            </span>
          {/if}
          <div class="tab-actions">
            <button
              class="tab-icon-btn"
              onclick={() => startRename(ranking)}
              title="Rename"
            >
              <IconPencil size={12} />
            </button>
            <button
              class="tab-icon-btn danger"
              onclick={() => (pendingDelete = ranking)}
              title="Delete"
            >
              <IconTrash size={12} />
            </button>
          </div>
        </div>
      {/if}
    {/each}
  </nav>

  <div class="footer">
    {#if isCollapsedView}
      <button
        class="glyph-add"
        onclick={() => {
          collapsed = false;
          creating = true;
        }}
        title="New ranking"
      >
        <IconPlus size={16} />
      </button>
      <button
        class="glyph-theme"
        onclick={cycleTheme}
        title={`${currentTheme.label} (click to change)`}
        aria-label={`${currentTheme.label}, click to change`}
      >
        <currentTheme.Icon size={16} />
      </button>
      <button class="glyph-logout" onclick={logout} title="Log out">
        <IconLogout size={16} />
      </button>
    {:else if creating}
      <div class="new-ranking-form">
        <input
          bind:this={newNameInput}
          bind:value={newName}
          placeholder="Ranking name"
          onkeydown={(e) => {
            if (e.key === "Enter") createRanking();
            if (e.key === "Escape") cancelCreate();
          }}
          disabled={saving}
        />
        <div class="form-actions">
          <button
            class="icon-btn"
            onclick={createRanking}
            disabled={saving || !newName.trim()}
          >
            <IconCheck size={14} />
          </button>
          <button class="icon-btn" onclick={cancelCreate} disabled={saving}>
            <IconX size={14} />
          </button>
        </div>
      </div>
    {:else}
      <button class="new-ranking-btn" onclick={() => (creating = true)}>
        <IconPlus size={14} />
        New Ranking
      </button>
      <div class="theme-switch" role="group" aria-label="Theme">
        {#each themeOptions as { value, label, Icon } (value)}
          <button
            class:active={theme.choice === value}
            onclick={() => theme.set(value)}
            title={label}
            aria-label={label}
            aria-pressed={theme.choice === value}
          >
            <Icon size={14} />
          </button>
        {/each}
      </div>
      <div class="account">
        <div class="avatar" aria-hidden="true">
          {#if auth.user?.image_url && !avatarFailed}
            <img src={auth.user.image_url} alt="" onerror={() => (avatarFailed = true)} />
          {:else if auth.user}
            <span class="initials">{initials}</span>
          {/if}
        </div>
        <span class="account-name" class:pending={!auth.user} title={accountName}>{accountName}</span>
        <button class="logout-btn" onclick={logout} title="Log out" aria-label="Log out">
          <IconLogout size={14} />
        </button>
      </div>
    {/if}
  </div>
</aside>

{#if pendingDelete}
  <DangerConfirm
    title="Delete this ranking?"
    body={`"${pendingDelete.name}" and everything in it will be permanently deleted, including every song in the list and every comparison you have made. This cannot be undone.`}
    confirmLabel="delete ranking"
    confirmPhrase={pendingDelete.name}
    onConfirm={() => deleteRanking(pendingDelete!)}
    onClose={() => (pendingDelete = null)}
  />
{/if}

<style>
  .sidebar {
    width: 220px;
    flex-shrink: 0;
    border-right: var(--border);
    background: var(--paper);
    display: flex;
    flex-direction: column;
    padding: 20px 16px;
    gap: 16px;
    transition: width 0.2s ease;
  }
  .sidebar.collapsed {
    width: 56px;
    padding: 20px 10px;
    align-items: center;
  }

  @media (max-width: 1199px) {
    .sidebar {
      position: fixed;
      left: 0;
      top: 0;
      height: 100%;
      z-index: 200;
      width: 280px;
      padding: 24px 16px;
      transform: translateX(-100%);
      transition: transform 0.2s ease;
    }
    .sidebar.drawer-open {
      transform: translateX(0);
    }
    .header .icon-btn {
      display: none;
    }
  }

  .header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-shrink: 0;
  }
  .collapsed .header {
    justify-content: center;
  }

  .label {
    font-family: var(--font-ui);
    font-size: 10px;
    letter-spacing: 1px;
    text-transform: uppercase;
    color: var(--text-muted);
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
  .icon-btn:disabled {
    opacity: 0.4;
    cursor: not-allowed;
  }

  .tabs {
    display: flex;
    flex-direction: column;
    gap: 8px;
    flex: 1;
    overflow-y: auto;
  }

  /* icon colours live on the row so the active and inactive states cannot drift apart */
  .tab-row {
    display: flex;
    align-items: center;
    border: var(--border);
    border-radius: 6px;
    padding: 0 6px 0 11px;
    min-height: 40px;
    gap: 4px;

    --icon: var(--text-muted);
    --icon-hover: var(--ink);
    --icon-hover-bg: var(--surface-hover);
    --icon-danger: var(--danger);
    --icon-sync: var(--spotify);
  }
  .tab-row.active {
    background: var(--ink);
    color: var(--paper);

    --icon: var(--on-ink-soft);
    --icon-hover: var(--on-ink-strong);
    --icon-hover-bg: var(--on-ink-hover);
    --icon-danger: var(--on-ink-danger);
    --icon-sync: var(--on-ink-spotify);
  }
  .tab-row.active .tab-link {
    color: var(--paper);
  }
  .tab-link {
    flex: 1;
    font-family: var(--font-serif);
    font-size: 16px;
    line-height: 1.2;
    color: var(--ink);
    text-decoration: none;
    word-break: break-word;
    padding: 9px 0;
  }

  .tab-actions {
    display: flex;
    gap: 0;
    flex-shrink: 0;
    opacity: 0;
    transition: opacity 0.15s;
  }
  .tab-row:hover .tab-actions {
    opacity: 1;
  }

  .tab-icon-btn {
    background: none;
    border: none;
    border-radius: 3px;
    width: 22px;
    height: 22px;
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
    color: var(--icon);
    flex-shrink: 0;
    padding: 0;
    transition: color 0.1s, background 0.1s;
  }
  .tab-icon-btn:hover {
    color: var(--icon-hover);
    background: var(--icon-hover-bg);
  }
  .tab-icon-btn.danger:hover {
    color: var(--icon-danger);
  }

  .sync-dot {
    display: flex;
    align-items: center;
    color: var(--icon-sync);
    flex-shrink: 0;
  }
  .sync-dot.error {
    color: var(--accent);
  }

  .rename-row {
    padding: 6px 6px 6px 8px;
  }

  .rename-input {
    flex: 1;
    border: none;
    border-bottom: 1px solid var(--text-muted);
    background: none;
    font-family: var(--font-serif);
    font-size: 15px;
    color: var(--ink);
    outline: none;
    padding: 2px 4px;
    min-width: 0;
  }

  .glyph-tab {
    display: flex;
    align-items: center;
    justify-content: center;
    position: relative;
    border: var(--border);
    border-radius: 6px;
    width: 36px;
    height: 36px;
    font-family: var(--font-serif);
    font-size: 16px;
    color: var(--ink);
    text-decoration: none;
  }
  .glyph-tab.active {
    background: var(--ink);
    color: var(--paper);
  }
  .glyph-tab.active::before {
    content: "";
    position: absolute;
    left: -4px;
    top: 6px;
    bottom: 6px;
    width: 2px;
    background: var(--accent);
    border-radius: 1px;
  }

  .footer {
    flex-shrink: 0;
    display: flex;
    flex-direction: column;
    gap: 6px;
  }

  .new-ranking-btn {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 6px;
    width: 100%;
    border: 1.5px dashed var(--ink);
    border-radius: 6px;
    padding: 10px;
    font-family: var(--font-serif);
    font-size: 15px;
    background: none;
    color: var(--ink);
    cursor: pointer;
  }

  .glyph-add {
    display: flex;
    align-items: center;
    justify-content: center;
    border: 1.5px dashed var(--ink);
    border-radius: 6px;
    width: 36px;
    height: 36px;
    background: none;
    color: var(--ink);
    cursor: pointer;
  }

  .new-ranking-form {
    display: flex;
    flex-direction: column;
    gap: 6px;
    border: var(--border);
    border-radius: 6px;
    padding: 8px;
  }
  .new-ranking-form input {
    border: none;
    border-bottom: 1px solid var(--text-muted);
    background: none;
    font-family: var(--font-serif);
    font-size: 15px;
    color: var(--ink);
    outline: none;
    padding: 2px 0;
    width: 100%;
  }
  .form-actions {
    display: flex;
    gap: 6px;
    justify-content: flex-end;
  }

  .theme-switch {
    display: flex;
    gap: 2px;
    padding: 2px;
    border: 1px solid var(--line-soft);
    border-radius: 6px;
  }
  .theme-switch button {
    flex: 1;
    display: flex;
    align-items: center;
    justify-content: center;
    height: 26px;
    border: none;
    border-radius: 4px;
    background: none;
    color: var(--text-muted);
    cursor: pointer;
  }
  .theme-switch button:hover {
    color: var(--ink);
  }
  .theme-switch button.active {
    background: var(--surface-active);
    color: var(--ink);
  }

  .account {
    display: flex;
    align-items: center;
    gap: 8px;
    width: 100%;
    padding: 6px 4px 6px 6px;
    min-width: 0;
  }
  .avatar {
    width: 26px;
    height: 26px;
    flex-shrink: 0;
    border-radius: 50%;
    overflow: hidden;
    border: 1px solid var(--line-soft);
    display: flex;
    align-items: center;
    justify-content: center;
    background: var(--surface-hover);
  }
  .avatar img {
    width: 100%;
    height: 100%;
    object-fit: cover;
    display: block;
  }
  .initials {
    font-family: var(--font-ui);
    font-size: 10px;
    font-weight: 600;
    letter-spacing: 0.3px;
    color: var(--text-muted);
  }
  /* min-width 0 here and on .account is what lets a long name truncate instead of widening the sidebar */
  .account-name {
    flex: 1;
    min-width: 0;
    font-family: var(--font-serif);
    font-size: 14px;
    color: var(--ink);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .account-name.pending {
    color: var(--text-muted);
  }

  .logout-btn {
    display: flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
    border: none;
    border-radius: 6px;
    padding: 6px;
    background: none;
    color: var(--text-muted);
    cursor: pointer;
    transition:
      color 0.1s,
      background 0.1s;
  }
  .logout-btn:hover {
    color: var(--danger);
    background: var(--danger-softer);
  }

  .glyph-theme,
  .glyph-logout {
    display: flex;
    align-items: center;
    justify-content: center;
    border: none;
    border-radius: 6px;
    width: 36px;
    height: 36px;
    background: none;
    color: var(--text-muted);
    cursor: pointer;
    transition:
      color 0.1s,
      background 0.1s;
  }
  .glyph-theme:hover {
    color: var(--ink);
    background: var(--surface-hover);
  }
  .glyph-logout:hover {
    color: var(--danger);
    background: var(--danger-softer);
  }
</style>
