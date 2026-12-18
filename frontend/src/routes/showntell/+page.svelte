<script lang="ts">
	import { onMount } from 'svelte';
	import { ArrowLeft } from '@lucide/svelte';
	import { API_URL } from '$lib/config';
	import { getUser, requireLogin } from '$lib/auth-client';
	import ShowntellFlow from '$lib/components/showntell/ShowntellFlow.svelte';
	import type { ShowntellState } from '$lib/components/showntell/types';

	let data = $state<ShowntellState | null>(null);
	let loadError = $state<string | null>(null);

	async function load() {
		const res = await fetch(`${API_URL}/showntell`, { credentials: 'include', cache: 'no-store' });
		if (!res.ok) throw new Error('could not load show n tell');
		data = await res.json();
	}

	async function send(path: string, body?: object): Promise<string | null> {
		const failed = 'could not save. try again';
		try {
			const res = await fetch(`${API_URL}/showntell${path}`, {
				method: 'POST',
				credentials: 'include',
				headers: { 'Content-Type': 'application/json' },
				body: body ? JSON.stringify(body) : undefined
			});
			const result = await res.json();
			if (!res.ok) {
				await load().catch(() => {});
				return result.error ?? failed;
			}
			data = result;
			return null;
		} catch (e) {
			console.error('Failed to save show n tell change:', e);
			return failed;
		}
	}

	const decide = (participate: boolean, projectId: number | null) =>
		send('', { participate, projectId });

	const vote = (projectId: number) => send(`/votes/${projectId}`);

	onMount(async () => {
		const user = await getUser();
		if (!user) {
			requireLogin();
			return;
		}
		try {
			await load();
		} catch (e) {
			loadError = e instanceof Error ? e.message : 'could not load show n tell';
		}
	});
</script>

<svelte:head>
	<title>show n tell - scraps</title>
</svelte:head>

<div class="mx-auto max-w-6xl px-6 pt-24 pb-24 md:px-12">
	<a
		href="/dashboard"
		class="mb-8 inline-flex cursor-pointer items-center gap-2 font-bold hover:underline"
	>
		<ArrowLeft size={20} />
		back to dashboard
	</a>
	{#if loadError}
		<p class="font-bold text-red-600">{loadError}</p>
	{:else if !data}
		<p class="text-gray-500">loading...</p>
	{:else}
		<ShowntellFlow {data} onDecide={decide} onVote={vote} />
	{/if}
</div>
