<script lang="ts">
	import { onMount } from 'svelte';
	import { Lightbulb } from '@lucide/svelte';
	import { API_URL } from '$lib/config';
	import { safeUrl } from '$lib/safeUrl';
	import { showToast } from '$lib/stores';

	interface Suggestion {
		id: number;
		name: string;
		image: string | null;
		description: string | null;
		vendorUrl: string;
		createdAt: string;
		userId: number;
		username: string | null;
	}

	let open = $state(false);
	let failed = $state(false);
	let suggestions = $state<Suggestion[] | null>(null);

	onMount(load);

	async function load() {
		failed = false;
		try {
			const res = await fetch(`${API_URL}/admin/item-suggestions`, { credentials: 'include' });
			if (!res.ok) throw new Error();
			suggestions = await res.json();
		} catch {
			failed = true;
		}
	}

	async function dismiss(id: number) {
		try {
			const res = await fetch(`${API_URL}/admin/item-suggestions/${id}`, {
				method: 'DELETE',
				credentials: 'include'
			});
			if (!res.ok) throw new Error();
			suggestions = suggestions?.filter((s) => s.id !== id) ?? null;
		} catch {
			showToast('failed to dismiss suggestion', 'error');
		}
	}

	function show() {
		open = true;
		if (failed) load();
	}
</script>

<svelte:window onkeydown={(e) => open && e.key === 'Escape' && (open = false)} />

<button
	onclick={show}
	class="flex cursor-pointer items-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed"
>
	<Lightbulb size={18} /> item suggestions{suggestions ? ` (${suggestions.length})` : ''}
</button>

{#if open}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && (open = false)}
		onkeydown={() => {}}
		role="dialog"
		aria-modal="true"
		aria-labelledby="suggestions-title"
		tabindex="-1"
	>
		<div
			class="flex max-h-[90vh] w-full max-w-2xl flex-col rounded-2xl border-4 border-black bg-white p-6"
		>
			<h2 id="suggestions-title" class="mb-4 text-2xl font-bold">item suggestions</h2>
			{#if failed}
				<p class="mb-4 text-sm text-red-600">couldn't load suggestions</p>
			{:else if !suggestions}
				<p class="mb-4 text-sm text-gray-500">loading...</p>
			{:else if suggestions.length === 0}
				<p class="mb-4 text-sm text-gray-500">no suggestions yet</p>
			{:else}
				<div class="mb-4 flex min-h-0 flex-col gap-3 overflow-y-auto">
					{#each suggestions as sg (sg.id)}
						<div class="flex shrink-0 gap-3 rounded-xl border-2 border-black p-3">
							{#if sg.image}
								<img
									loading="lazy"
									decoding="async"
									src={safeUrl(sg.image)}
									alt=""
									class="h-16 w-16 shrink-0 rounded-lg border-2 border-black object-cover"
								/>
							{/if}
							<div class="min-w-0 flex-1">
								<div class="flex items-start justify-between gap-2">
									<p class="min-w-0 font-bold break-words">{sg.name}</p>
									<button
										onclick={() => dismiss(sg.id)}
										class="shrink-0 cursor-pointer rounded-full border-2 border-black px-2 py-0.5 text-xs font-bold hover:bg-gray-100"
										>dismiss</button
									>
								</div>
								{#if sg.description}
									<p class="text-sm break-words whitespace-pre-line text-gray-600">
										{sg.description}
									</p>
								{/if}
								<a
									href={safeUrl(sg.vendorUrl)}
									target="_blank"
									rel="noopener noreferrer"
									class="block truncate text-sm underline">{sg.vendorUrl}</a
								>
								<p class="mt-1 text-xs text-gray-400">
									<a href="/admin/users/{sg.userId}" class="hover:underline"
										>{sg.username ?? `user #${sg.userId}`}</a
									>
									· {new Date(sg.createdAt).toLocaleDateString('en-US', {
										month: 'short',
										day: 'numeric'
									})}
								</p>
							</div>
						</div>
					{/each}
				</div>
			{/if}
			<button
				onclick={() => (open = false)}
				class="cursor-pointer self-start rounded-full border-4 border-black px-4 py-2 font-bold hover:border-dashed"
			>
				close
			</button>
		</div>
	</div>
{/if}
