const SKIPPED = ['/admin', '/auth', '/demo'];

function isUnder(path: string, base: string): boolean {
	return path === base || path.startsWith(`${base}/`);
}

export function claimShowntellVisit(userId: number, path: string): boolean {
	if (SKIPPED.some((base) => isUnder(path, base))) return false;
	const key = `showntell-visited:${userId}`;
	try {
		if (localStorage.getItem(key)) return false;
		localStorage.setItem(key, '1');
	} catch {
		return false;
	}
	return !isUnder(path, '/showntell');
}
