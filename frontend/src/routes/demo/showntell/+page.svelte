<script lang="ts">
	import ShowntellFlow from '$lib/components/showntell/ShowntellFlow.svelte';
	import type {
		ShowntellEligibleProject,
		ShowntellEntry,
		ShowntellState
	} from '$lib/components/showntell/types';

	const myProjects: ShowntellEligibleProject[] = [
		{ id: 90001, name: 'pixel weather station', image: null, status: 'shipped', hours: 14.5 },
		{ id: 90002, name: 'cardboard arcade cabinet', image: null, status: 'under_review', hours: 9 },
		{ id: 90003, name: 'tiny synth', image: null, status: 'shipped', hours: 22.3 }
	];
	const myEntries: ShowntellEntry[] = myProjects.map((p) => ({
		id: p.id,
		name: p.name,
		description: 'a demo project made by you.',
		image: null,
		githubUrl: 'https://example.com/repo',
		playableUrl: 'https://example.com/demo',
		hours: p.hours,
		userId: 1,
		username: 'you',
		avatar: null,
		votes: 0,
		voted: false
	}));
	const others: ShowntellEntry[] = [
		{
			id: 91001,
			name: 'plant watering bot',
			description: 'an esp32 that waters my basil when the soil gets dry.',
			image: null,
			githubUrl: 'https://example.com/repo',
			playableUrl: 'https://example.com/demo',
			hours: 18.2,
			userId: 2,
			username: 'sam',
			avatar: null,
			votes: 4,
			voted: false
		},
		{
			id: 91002,
			name: 'lofi radio site',
			description: 'a website that streams lofi beats with a little pixel cat.',
			image: null,
			githubUrl: 'https://example.com/repo',
			playableUrl: 'https://example.com/demo',
			hours: 11,
			userId: 3,
			username: 'riley',
			avatar: null,
			votes: 2,
			voted: false
		},
		{
			id: 91003,
			name: 'keyboard from scratch',
			description: 'hand-wired 40% keyboard with a 3d printed case.',
			image: null,
			githubUrl: 'https://example.com/repo',
			playableUrl: null,
			hours: 31.7,
			userId: 4,
			username: 'jo',
			avatar: null,
			votes: 7,
			voted: false
		}
	];

	const byVotes = (entries: ShowntellEntry[]) => [...entries].sort((a, b) => b.votes - a.votes);

	const fresh = (eligible: ShowntellEligibleProject[]): ShowntellState => ({
		decided: false,
		participating: false,
		projectId: null,
		eligibleProjects: eligible,
		maxVotes: 3,
		entries: eligible.length === 0 ? byVotes(others) : []
	});

	let noProjects = $state(false);
	let data = $state<ShowntellState>(fresh(myProjects));
	let run = $state(0);

	function reset(empty: boolean) {
		noProjects = empty;
		run += 1;
		data = fresh(empty ? [] : myProjects);
	}

	async function decide(participate: boolean, projectId: number | null): Promise<string | null> {
		const mine = myEntries.find((e) => e.id === projectId);
		data = {
			decided: true,
			participating: participate,
			projectId: participate ? projectId : null,
			eligibleProjects: [],
			maxVotes: 3,
			entries: byVotes(participate && mine ? [...others, mine] : others)
		};
		return null;
	}

	async function vote(projectId: number): Promise<string | null> {
		data.entries = byVotes(
			data.entries.map((e) => (e.id === projectId ? { ...e, voted: true, votes: e.votes + 1 } : e))
		);
		return null;
	}
</script>

<svelte:head>
	<title>show n tell (demo) - scraps</title>
</svelte:head>

<div class="mx-auto max-w-6xl px-6 pt-24 pb-24 md:px-12">
	<div class="mb-6 flex flex-wrap items-center gap-2 text-sm">
		<span class="text-xs text-gray-400">demo · nothing is saved, data is fake</span>
		<button
			onclick={() => reset(false)}
			class="cursor-pointer rounded-full border-4 border-black px-3 py-1 font-bold transition-all hover:border-dashed"
		>
			start over
		</button>
		<button
			onclick={() => reset(!noProjects)}
			class="cursor-pointer rounded-full border-4 border-black px-3 py-1 font-bold transition-all hover:border-dashed {noProjects
				? 'bg-black text-white'
				: ''}"
		>
			user with no eligible projects
		</button>
	</div>
	{#key run}
		<ShowntellFlow {data} onDecide={decide} onVote={vote} />
	{/key}
</div>
