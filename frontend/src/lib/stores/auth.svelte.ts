interface User {
	spotify_id: string;
	display_name: string | null;
	image_url: string | null;
}

let token = $state<string | null>(null);
let user = $state<User | null>(null);
// a stored token is never checked up front, so the ui needs to tell "still loading" apart from "failed"
let userFailed = $state(false);
// survives clear() so /login can tell an expiry apart from a deliberate logout
let sessionExpired = $state(false);

function init() {
	if (typeof localStorage !== 'undefined') {
		token = localStorage.getItem('token');
	}
}

function setToken(t: string) {
	token = t;
	localStorage.setItem('token', t);
	sessionExpired = false;
}

function setUser(u: User) {
	user = u;
	userFailed = false;
}

function failUser() {
	userFailed = true;
}

function clear() {
	token = null;
	user = null;
	userFailed = false;
	localStorage.removeItem('token');
}

function expire() {
	clear();
	sessionExpired = true;
}

function consumeSessionExpired(): boolean {
	const wasExpired = sessionExpired;
	sessionExpired = false;
	return wasExpired;
}

export const auth = {
	get token() { return token; },
	get user() { return user; },
	get userFailed() { return userFailed; },
	init,
	setToken,
	setUser,
	failUser,
	clear,
	expire,
	consumeSessionExpired
};
