export interface BaseSong {
	id: number;
	title: string;
	artist_name: string;
	album_name: string | null;
	album_art_url: string | null;
	spotify_album_id: string | null;
}

export interface ImportSong extends BaseSong {
	spotify_track_id: string;
	duration_ms: number;
}

export interface RankedSong extends BaseSong {
	elo_score: number;
	matchup_count: number;
}
