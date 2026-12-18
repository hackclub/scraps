<script lang="ts">
	import { flip } from 'svelte/animate';
	import ConfirmModal from '$lib/components/ConfirmModal.svelte';
	import ProjectPlaceholder from '$lib/components/ProjectPlaceholder.svelte';
	import { formatHours } from '$lib/utils';
	import ShowntellProjectModal from './ShowntellProjectModal.svelte';
	import ShowntellVoteButton from './ShowntellVoteButton.svelte';
	import type { ShowntellEntry } from './types';

	let {
		entries,
		mineId = null,
		maxVotes,
		onVote
	}: {
		entries: ShowntellEntry[];
		mineId?: number | null;
		maxVotes: number;
		onVote: (projectId: number) => Promise<string | null>;
	} = $props();

	let openId = $state<number | null>(null);
	let confirmingId = $state<number | null>(null);
	let busy = $state(false);
	let error = $state<string | null>(null);

	let open = $derived(entries.find((e) => e.id === openId) ?? null);
	let votesLeft = $derived(Math.max(0, maxVotes - entries.filter((e) => e.voted).length));

	let confirming = $derived(entries.find((e) => e.id === confirmingId) ?? null);

	function askToVote(projectId: number) {
		error = null;
		confirmingId = projectId;
	}

	async function vote() {
		if (busy || confirmingId === null) return;
		busy = true;
		error = await onVote(confirmingId);
		busy = false;
		confirmingId = null;
	}

	function cancelVote() {
		if (!busy) confirmingId = null;
	}

	function closeProject() {
		if (confirmingId !== null) cancelVote();
		else openId = null;
	}
</script>

{#if entries.length === 0}
	<div class="rounded-2xl border-4 border-dashed border-gray-300 p-12 text-center">
		<p class="text-lg text-gray-500">no projects yet. check back soon!</p>
	</div>
{:else}
	<p class="mb-6 font-bold" aria-live="polite">
		you have {votesLeft} of {maxVotes} votes left. votes are final.
	</p>
	{#if error}
		<p class="mb-6 font-bold text-red-600" role="alert">{error}</p>
	{/if}
	<div class="grid grid-cols-1 gap-6 md:grid-cols-2 lg:grid-cols-3">
		{#each entries as project (project.id)}
			<div
				animate:flip={{ duration: 400 }}
				class="relative flex flex-col overflow-hidden rounded-2xl border-4 border-black bg-white transition-shadow duration-200 {project.id ===
				mineId
					? 'shadow-[6px_6px_0px_0px_rgba(0,0,0,1)]'
					: ''}"
			>
				{#if project.id === mineId}
					<span
						class="absolute top-2 left-2 z-10 rounded-full border-2 border-black bg-white px-2 py-0.5 text-xs font-bold"
						>yours</span
					>
				{/if}
				<button
					type="button"
					onclick={() => (openId = project.id)}
					class="flex w-full flex-1 cursor-pointer flex-col text-left hover:bg-gray-50"
				>
					<div class="h-40 w-full overflow-hidden border-b-4 border-black">
						{#if project.image}
							<img src={project.image} alt={project.name} class="h-full w-full object-cover" />
						{:else}
							<ProjectPlaceholder seed={project.id} />
						{/if}
					</div>
					<div class="flex w-full flex-1 flex-col p-4">
						<h3 class="mb-2 truncate text-lg font-bold">{project.name}</h3>
						<p class="line-clamp-2 flex-1 text-sm text-gray-600">{project.description}</p>
						<div class="mt-3 flex items-center justify-between gap-2 text-sm text-gray-500">
							<span class="flex min-w-0 items-center gap-2">
								{#if project.avatar}
									<img
										src={project.avatar}
										alt=""
										class="h-6 w-6 shrink-0 rounded-full border-2 border-black"
									/>
								{/if}
								<span class="truncate">by {project.username || 'anonymous'}</span>
							</span>
							<span class="shrink-0">{formatHours(project.hours)}h</span>
						</div>
					</div>
				</button>
				<div class="px-4 pb-4">
					<ShowntellVoteButton
						{project}
						mine={project.id === mineId}
						{votesLeft}
						{busy}
						onVote={askToVote}
					/>
				</div>
			</div>
		{/each}
	</div>
{/if}

{#if open}
	<ShowntellProjectModal project={open} {error} onClose={closeProject}>
		<ShowntellVoteButton
			project={open}
			mine={open.id === mineId}
			{votesLeft}
			{busy}
			onVote={askToVote}
		/>
	</ShowntellProjectModal>
{/if}

{#if confirming}
	<ConfirmModal
		title={`vote for "${confirming.name}"?`}
		message={`this uses 1 of your ${votesLeft} ${votesLeft === 1 ? 'vote' : 'votes'} left. you can't take it back.`}
		confirmText="yes, vote"
		confirmStyle="success"
		loading={busy}
		onConfirm={vote}
		onCancel={cancelVote}
	/>
{/if}
