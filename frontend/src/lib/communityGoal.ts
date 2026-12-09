import { API_URL } from '$lib/config';

export interface CommunityGoal {
	reward: string;
	endsAt: string;
	targetHours: number | null;
	targetProjects: number | null;
	reached: boolean;
	ended: boolean;
}

export interface CommunityGoalState {
	goal: CommunityGoal | null;
	visible: boolean;
	current: { hours: number; projects: number };
}

export async function fetchCommunityGoal(
	path = '/community-goal'
): Promise<CommunityGoalState | null> {
	const res = await fetch(`${API_URL}${path}`, { credentials: 'include' });
	if (!res.ok) return null;
	return res.json();
}

export function formatGoalDeadline(iso: string): string {
	return new Date(iso).toLocaleDateString('en-US', {
		month: 'short',
		day: 'numeric',
		timeZone: 'America/New_York'
	});
}
