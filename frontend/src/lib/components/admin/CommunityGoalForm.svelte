<script lang="ts">
	import { onMount } from 'svelte';
	import { Goal } from '@lucide/svelte';
	import { API_URL } from '$lib/config';
	import { fetchCommunityGoal, type CommunityGoalState } from '$lib/communityGoal';

	let goalState = $state<CommunityGoalState | null>(null);
	let reward = $state('');
	let endsAt = $state('');
	let useHours = $state(true);
	let useProjects = $state(false);
	let targetHours = $state<number | null>(null);
	let targetProjects = $state<number | null>(null);
	let saving = $state(false);
	let error = $state<string | null>(null);
	let saved = $state(false);

	function toLocalInput(iso: string): string {
		const d = new Date(iso);
		const pad = (n: number) => String(n).padStart(2, '0');
		return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
	}

	function fill(next: CommunityGoalState | null) {
		goalState = next;
		const goal = next?.goal;
		if (!goal) return;
		reward = goal.reward;
		endsAt = toLocalInput(goal.endsAt);
		useHours = goal.targetHours != null;
		useProjects = goal.targetProjects != null;
		targetHours = goal.targetHours;
		targetProjects = goal.targetProjects;
	}

	async function send(method: 'PUT' | 'DELETE', body?: object) {
		saving = true;
		error = null;
		saved = false;
		try {
			const res = await fetch(`${API_URL}/admin/community-goal`, {
				method,
				credentials: 'include',
				headers: { 'Content-Type': 'application/json' },
				body: body ? JSON.stringify(body) : undefined
			});
			const data = await res.json();
			if (!res.ok || data.error) {
				error = data.error ?? 'Failed to save community goal';
				return;
			}
			if (method === 'DELETE') {
				reward = '';
				endsAt = '';
				targetHours = null;
				targetProjects = null;
				useHours = true;
				useProjects = false;
			}
			fill(data);
			saved = true;
		} catch {
			error = 'Failed to save community goal';
		} finally {
			saving = false;
		}
	}

	function save() {
		if (!endsAt) {
			error = 'Pick an end date';
			return;
		}
		send('PUT', {
			reward,
			endsAt: new Date(endsAt).toISOString(),
			targetHours: useHours ? targetHours : null,
			targetProjects: useProjects ? targetProjects : null
		});
	}

	async function toggleVisible() {
		if (!goalState) return;
		saving = true;
		error = null;
		try {
			const res = await fetch(`${API_URL}/admin/site-settings/community_goal`, {
				method: 'PUT',
				credentials: 'include',
				headers: { 'Content-Type': 'application/json' },
				body: JSON.stringify({ enabled: !goalState.visible })
			});
			const data = await res.json();
			if (!res.ok || data.error) {
				error = data.error ?? 'Failed to change visibility';
				return;
			}
			goalState.visible = data.communityGoal === true;
		} catch {
			error = 'Failed to change visibility';
		} finally {
			saving = false;
		}
	}

	function remove() {
		if (!confirm('Remove the community goal? This deletes it.')) return;
		send('DELETE');
	}

	onMount(async () => {
		try {
			fill(await fetchCommunityGoal('/admin/community-goal'));
		} catch {
			error = 'Failed to load community goal';
		}
	});
</script>

<div class="mb-6 rounded-2xl border-4 border-black p-6">
	<div class="mb-1 flex items-center justify-between gap-2">
		<h3 class="flex items-center gap-2 text-lg font-bold">
			<Goal size={20} />
			community goal
		</h3>
		{#if goalState}
			<div class="flex items-center gap-3">
				<span class="text-sm text-gray-500">
					{!goalState.goal
						? 'no goal set'
						: goalState.visible
							? 'shown on the dashboard'
							: 'hidden from users'}
				</span>
				<button
					onclick={toggleVisible}
					disabled={saving}
					role="switch"
					aria-checked={goalState.visible}
					aria-label="show community goal on the dashboard"
					class="relative h-9 w-16 shrink-0 cursor-pointer rounded-full border-4 border-black transition-all disabled:opacity-50 {goalState.visible
						? 'bg-black'
						: 'bg-white'}"
				>
					<span
						class="absolute top-0.5 h-5 w-5 rounded-full transition-all {goalState.visible
							? 'left-8 bg-white'
							: 'left-0.5 bg-black'}"
					></span>
				</button>
			</div>
		{/if}
	</div>
	<p class="mb-4 text-sm text-gray-500">
		counts all shipped work, same as total shipped hours above.
		{#if goalState}now: {goalState.current.hours.toLocaleString()}h across {goalState.current.projects.toLocaleString()}
			projects{/if}
	</p>

	<div class="flex flex-col gap-4">
		<label class="flex flex-col gap-1">
			<span class="text-sm font-bold">reward</span>
			<textarea
				bind:value={reward}
				rows="2"
				maxlength="500"
				placeholder="everyone who shipped gets a sticker pack"
				class="rounded-lg border-2 border-black px-3 py-2"
			></textarea>
		</label>

		<label class="flex flex-col gap-1">
			<span class="text-sm font-bold">has to be done by (your local time)</span>
			<input
				type="datetime-local"
				bind:value={endsAt}
				class="rounded-lg border-2 border-black px-3 py-2"
			/>
		</label>

		<div class="flex flex-col gap-2">
			<span class="text-sm font-bold">what's needed</span>
			<div class="flex flex-wrap items-center gap-3">
				<label class="flex items-center gap-2">
					<input type="checkbox" bind:checked={useHours} />
					<span>total shipped hours</span>
				</label>
				{#if useHours}
					<input
						type="number"
						min="1"
						step="any"
						bind:value={targetHours}
						placeholder="e.g. 5000"
						class="w-32 rounded-lg border-2 border-black px-3 py-1"
					/>
				{/if}
			</div>
			<div class="flex flex-wrap items-center gap-3">
				<label class="flex items-center gap-2">
					<input type="checkbox" bind:checked={useProjects} />
					<span>total shipped projects</span>
				</label>
				{#if useProjects}
					<input
						type="number"
						min="1"
						step="1"
						bind:value={targetProjects}
						placeholder="e.g. 400"
						class="w-32 rounded-lg border-2 border-black px-3 py-1"
					/>
				{/if}
			</div>
		</div>

		<div class="flex flex-wrap items-center gap-3">
			<button
				onclick={save}
				disabled={saving}
				class="cursor-pointer rounded-full border-4 border-black bg-black px-5 py-2 font-bold text-white transition-all hover:bg-gray-800 disabled:opacity-50"
			>
				{saving ? 'saving...' : goalState?.goal ? 'update goal' : 'start goal'}
			</button>
			{#if goalState?.goal}
				<button
					onclick={remove}
					disabled={saving}
					class="cursor-pointer rounded-full border-4 border-black px-5 py-2 font-bold transition-all hover:border-dashed disabled:opacity-50"
				>
					remove
				</button>
			{/if}
			{#if saved}<span class="text-sm font-bold text-green-700">saved</span>{/if}
		</div>
		{#if error}
			<div class="rounded-lg bg-red-50 p-3 text-sm text-red-600">{error}</div>
		{/if}
	</div>
</div>
