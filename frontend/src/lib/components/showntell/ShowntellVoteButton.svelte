<script lang="ts">
	import { ThumbsUp } from '@lucide/svelte';
	import type { ShowntellEntry } from './types';

	let {
		project,
		mine,
		votesLeft,
		busy,
		onVote
	}: {
		project: ShowntellEntry;
		mine: boolean;
		votesLeft: number;
		busy: boolean;
		onVote: (projectId: number) => void;
	} = $props();

	let blocked = $derived(mine || project.voted || votesLeft <= 0);
	let label = $derived(
		mine ? 'your project' : project.voted ? 'voted' : votesLeft <= 0 ? 'no votes left' : 'vote'
	);
</script>

<button
	type="button"
	onclick={() => onVote(project.id)}
	disabled={busy || blocked}
	class="flex w-full items-center justify-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all {project.voted
		? 'bg-black text-white'
		: ''} {blocked
		? 'cursor-not-allowed' + (project.voted ? '' : ' opacity-40')
		: 'cursor-pointer hover:border-dashed disabled:cursor-wait'}"
>
	<ThumbsUp size={18} />
	{label} · {project.votes}
</button>
