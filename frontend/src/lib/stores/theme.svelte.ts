export type ThemeChoice = 'system' | 'light' | 'dark';

const STORAGE_KEY = 'theme';

let choice = $state<ThemeChoice>('system');

function systemTheme() {
	return window.matchMedia('(prefers-color-scheme: dark)');
}

function apply() {
	document.documentElement.dataset.theme =
		choice === 'system' ? (systemTheme().matches ? 'dark' : 'light') : choice;
}

// app.html already set the theme before first paint; this keeps it in step afterwards
function init() {
	try {
		const saved = localStorage.getItem(STORAGE_KEY);
		if (saved === 'light' || saved === 'dark') choice = saved;
	} catch { /* storage blocked, stay on system */ }
	apply();
	systemTheme().addEventListener('change', apply);
}

function set(next: ThemeChoice) {
	choice = next;
	apply();
	try {
		localStorage.setItem(STORAGE_KEY, next);
	} catch { /* storage blocked, the choice lasts until reload */ }
}

export const theme = {
	get choice() { return choice; },
	init,
	set
};
