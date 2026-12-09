<script lang="ts">
	import { onMount } from 'svelte';
	import { Goal, PartyPopper } from '@lucide/svelte';
	import {
		fetchCommunityGoal,
		formatGoalDeadline,
		type CommunityGoalState
	} from '$lib/communityGoal';

	let data = $state<CommunityGoalState | null>(null);

	let bars = $derived.by(() => {
		const goal = data?.goal;
		if (!goal || !data) return [];
		const list: { label: string; current: number; target: number }[] = [];
		if (goal.targetHours) {
			list.push({ label: 'shipped hours', current: data.current.hours, target: goal.targetHours });
		}
		if (goal.targetProjects) {
			list.push({
				label: 'shipped projects',
				current: data.current.projects,
				target: goal.targetProjects
			});
		}
		return list;
	});

	onMount(async () => {
		try {
			data = await fetchCommunityGoal();
		} catch (e) {
			console.error('Failed to load community goal:', e);
		}
	});
</script>

{#if data?.goal}
	{@const goal = data.goal}
	<div
		class="mt-8 rounded-2xl border-4 border-black bg-white p-6 shadow-[6px_6px_0px_0px_rgba(0,0,0,1)]"
	>
		<div class="mb-4 flex flex-wrap items-center justify-between gap-2">
			<h2 class="flex items-center gap-2 text-2xl font-bold">
				<Goal size={24} />
				community goal
			</h2>
			{#if goal.reached}
				<span
					class="flex items-center gap-1 rounded-full border-2 border-black bg-black px-3 py-1 text-sm font-bold text-white"
				>
					<PartyPopper size={14} /> reached!
				</span>
			{:else}
				<span class="text-sm font-bold text-gray-600">
					{goal.ended ? 'ended' : 'ends'}
					{formatGoalDeadline(goal.endsAt)}
				</span>
			{/if}
		</div>
		<p class="mb-4 text-lg font-bold whitespace-pre-line">{goal.reward}</p>

		<div class="flex flex-col gap-4">
			{#each bars as bar (bar.label)}
				{@const pct = Math.min(100, (bar.current / bar.target) * 100)}
				<div>
					<div class="mb-1 flex items-baseline justify-between gap-2">
						<span class="font-bold">{bar.label}</span>
						<span class="text-sm font-bold">
							{bar.current.toLocaleString()} / {bar.target.toLocaleString()}
						</span>
					</div>
					<div
						class="h-6 w-full overflow-hidden rounded-full border-4 border-black"
						role="progressbar"
						aria-label={bar.label}
						aria-valuemin={0}
						aria-valuemax={bar.target}
						aria-valuenow={bar.current}
					>
						<div class="h-full bg-black transition-all" style="width: {pct}%"></div>
					</div>
				</div>
			{/each}
		</div>
	</div>
{/if}
