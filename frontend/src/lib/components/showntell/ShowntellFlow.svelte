<script lang="ts">
	import { fade, slide } from 'svelte/transition';
	import { Check, X, ArrowLeft, Presentation } from '@lucide/svelte';
	import ConfirmModal from '$lib/components/ConfirmModal.svelte';
	import ProjectPlaceholder from '$lib/components/ProjectPlaceholder.svelte';
	import { formatHours } from '$lib/utils';
	import ShowntellGallery from './ShowntellGallery.svelte';
	import type { ShowntellState } from './types';

	let {
		data,
		onDecide,
		onVote
	}: {
		data: ShowntellState;
		onDecide: (participate: boolean, projectId: number | null) => Promise<string | null>;
		onVote: (projectId: number) => Promise<string | null>;
	} = $props();

	let step = $state<'ask' | 'pick'>('ask');
	let selectedId = $state<number | null>(null);
	let confirming = $state<'yes' | 'no' | null>(null);
	let saving = $state(false);
	let justEntered = $state(false);
	let error = $state<string | null>(null);

	let selected = $derived(data.eligibleProjects.find((p) => p.id === selectedId) ?? null);

	$effect(() => {
		if (!justEntered) return;
		const timer = setTimeout(() => (justEntered = false), 3000);
		return () => clearTimeout(timer);
	});

	async function submit() {
		if (!confirming) return;
		saving = true;
		error = null;
		const participate = confirming === 'yes';
		const err = await onDecide(participate, participate ? selectedId : null);
		saving = false;
		confirming = null;
		if (err) error = err;
		else {
			justEntered = participate;
			step = 'ask';
			selectedId = null;
		}
	}
</script>

{#if !data.decided && data.eligibleProjects.length > 0}
	{#if step === 'ask'}
		<div
			class="rounded-3xl border-4 border-black bg-white p-6 shadow-[8px_8px_0px_0px_rgba(0,0,0,1)] md:p-10"
		>
			<div class="mb-4 flex items-start gap-4">
				<Presentation size={40} class="shrink-0" />
				<h2 class="text-3xl font-bold md:text-4xl">do you want to take part in show n tell?</h2>
			</div>
			<p class="mb-4 text-gray-600">
				you'll be able to show off one of your projects that got shipped to scraps, for others to
				vote on.
			</p>
			<p class="mb-8 font-bold text-black">
				this is a one time choice, so make sure to choose wisely!
			</p>
			<div class="flex flex-col gap-3 sm:flex-row">
				<button
					onclick={() => (step = 'pick')}
					class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black bg-black px-6 py-3 text-lg font-bold text-white transition-all hover:bg-gray-800"
				>
					<Check size={20} /> yes, i'm in
				</button>
				<button
					onclick={() => (confirming = 'no')}
					class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black px-6 py-3 text-lg font-bold transition-all hover:border-dashed"
				>
					<X size={20} /> no thanks
				</button>
			</div>
		</div>
	{:else}
		<button
			onclick={() => {
				step = 'ask';
				selectedId = null;
			}}
			class="mb-6 inline-flex cursor-pointer items-center gap-2 font-bold hover:underline"
		>
			<ArrowLeft size={20} /> back
		</button>
		<h2 class="mb-2 text-3xl font-bold md:text-4xl">which project do you want to show?</h2>
		<p class="mb-6 text-gray-600">only shipped projects and projects under review can be picked.</p>

		<div class="mb-8 grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
			{#each data.eligibleProjects as project (project.id)}
				<button
					onclick={() => (selectedId = project.id)}
					class="relative flex cursor-pointer flex-col overflow-hidden rounded-2xl border-4 border-black bg-white text-left transition-all {selectedId ===
					project.id
						? 'shadow-[6px_6px_0px_0px_rgba(0,0,0,1)]'
						: 'opacity-80 hover:border-dashed hover:opacity-100'}"
				>
					{#if selectedId === project.id}
						<span
							class="absolute top-2 right-2 z-10 flex h-8 w-8 items-center justify-center rounded-full border-2 border-black bg-black text-white"
						>
							<Check size={18} />
						</span>
					{/if}
					<div class="h-32 overflow-hidden border-b-4 border-black">
						{#if project.image}
							<img src={project.image} alt={project.name} class="h-full w-full object-cover" />
						{:else}
							<ProjectPlaceholder seed={project.id} />
						{/if}
					</div>
					<div class="flex items-center justify-between gap-2 p-3">
						<span class="truncate font-bold">{project.name}</span>
						<span
							class="shrink-0 rounded-full px-2 py-0.5 text-xs {project.status === 'shipped'
								? 'bg-green-100'
								: 'bg-blue-100'}"
						>
							{project.status === 'shipped' ? 'shipped' : 'under review'} · {formatHours(
								project.hours
							)}h
						</span>
					</div>
				</button>
			{/each}
		</div>
		<button
			onclick={() => (confirming = 'yes')}
			disabled={!selected}
			class="w-full cursor-pointer rounded-full border-4 border-black bg-black px-6 py-3 text-lg font-bold text-white transition-all hover:bg-gray-800 disabled:cursor-not-allowed disabled:opacity-30 sm:w-auto"
		>
			{selected ? `enter "${selected.name}"` : 'pick a project'}
		</button>
	{/if}

	{#if error}
		<p class="mt-4 font-bold text-red-600">{error}</p>
	{/if}

	{#if confirming}
		<ConfirmModal
			title={confirming === 'yes' ? `enter "${selected?.name}"?` : 'skip show n tell?'}
			message={confirming === 'yes'
				? "this will be your show n tell project. this is final: you can't switch projects or back out."
				: 'are you sure?'}
			confirmText={confirming === 'yes' ? "yes, it's final" : 'yes, skip it'}
			confirmStyle={confirming === 'yes' ? 'success' : 'danger'}
			loading={saving}
			onConfirm={submit}
			onCancel={() => (confirming = null)}
		/>
	{/if}
{:else}
	<h1 class="mb-8 text-4xl font-bold md:text-5xl">show n tell</h1>
	{#if justEntered}
		<div class="pb-8" out:slide={{ delay: 400, duration: 250 }}>
			<div
				role="status"
				class="rounded-2xl border-4 border-black bg-white p-4 font-bold"
				out:fade={{ duration: 400 }}
			>
				you're in! your project is on the show n tell page below.
			</div>
		</div>
	{:else if !data.participating}
		<div class="mb-8 rounded-2xl border-4 border-black bg-white p-4 font-bold">
			{#if !data.decided}
				you don't have a shipped or under-review project yet, so you can't enter. here's what
				everyone is showing.
			{:else}
				you chose not to take part in show n tell. here's what everyone else is showing.
			{/if}
		</div>
	{/if}
	<h2 class="mb-6 text-3xl font-bold">
		show n tell projects <span class="text-gray-400">({data.entries.length})</span>
	</h2>
	<ShowntellGallery
		entries={data.entries}
		mineId={data.projectId}
		maxVotes={data.maxVotes}
		{onVote}
	/>
{/if}
