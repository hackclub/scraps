export interface ShowntellEligibleProject {
	id: number;
	name: string;
	image: string | null;
	status: 'shipped' | 'under_review';
	hours: number;
}

export interface ShowntellEntry {
	id: number;
	name: string;
	description: string;
	image: string | null;
	githubUrl: string | null;
	playableUrl: string | null;
	hours: number;
	userId: number;
	username: string | null;
	avatar: string | null;
	votes: number;
	voted: boolean;
}

export interface ShowntellState {
	decided: boolean;
	participating: boolean;
	projectId: number | null;
	eligibleProjects: ShowntellEligibleProject[];
	maxVotes: number;
	entries: ShowntellEntry[];
}
