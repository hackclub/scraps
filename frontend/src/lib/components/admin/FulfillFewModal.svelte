<script lang="ts">
	import { untrack } from 'svelte';
	import { SvelteSet } from 'svelte/reactivity';
	import { Check } from '@lucide/svelte';
	import QuantityBadge from './QuantityBadge.svelte';

	interface FulfillOption {
		id: number;
		itemName: string;
		itemImage: string;
		quantity: number;
		size: string | null;
		hq: boolean;
		differentAddress: boolean;
	}

	let {
		options,
		username,
		hasSlack,
		savedMessage,
		loading,
		tracking = $bindable(),
		onconfirm,
		onclose
	}: {
		options: FulfillOption[];
		username: string;
		hasSlack: boolean;
		savedMessage: string;
		loading: boolean;
		tracking: string;
		onconfirm: (ids: number[], message?: string) => void;
		onclose: () => void;
	} = $props();

	const picked = new SvelteSet<number>(
		untrack(() => options.filter((o) => !o.hq && !o.differentAddress).map((o) => o.id))
	);
	let message = $state(untrack(() => savedMessage));
	let pickedOptions = $derived(options.filter((o) => picked.has(o.id)));
	let pickedIds = $derived(pickedOptions.map((o) => o.id));
	let pickedItems = $derived(pickedOptions.reduce((sum, o) => sum + o.quantity, 0));

	function toggle(id: number) {
		if (!picked.delete(id)) picked.add(id);
	}

	function pickOnly(list: FulfillOption[]) {
		picked.clear();
		for (const o of list) picked.add(o.id);
	}

	function close() {
		if (!loading) onclose();
	}
</script>

<svelte:window onkeydown={(e) => e.key === 'Escape' && close()} />

<div
	class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
	onclick={(e) => e.target === e.currentTarget && close()}
	onkeydown={() => {}}
	role="dialog"
	aria-modal="true"
	aria-labelledby="fulfill-few-title"
	tabindex="-1"
>
	<div
		class="flex max-h-[90vh] w-full max-w-md flex-col overflow-y-auto rounded-2xl border-4 border-black bg-white p-6"
	>
		<h2 id="fulfill-few-title" class="mb-1 text-2xl font-bold">fulfill a few</h2>
		<p class="mb-3 text-sm text-gray-600">
			tick what you're sending to <span class="font-bold">@{username}</span>. the rest stays
			unfulfilled.
		</p>
		<div class="mb-3 flex flex-wrap gap-2 text-xs font-bold">
			<button
				onclick={() => pickOnly(options.filter((o) => !o.hq && !o.differentAddress))}
				class="cursor-pointer rounded-full border-2 border-black px-3 py-1 hover:border-dashed"
				>not HQ</button
			>
			<button
				onclick={() => pickOnly(options.filter((o) => o.hq && !o.differentAddress))}
				class="cursor-pointer rounded-full border-2 border-black px-3 py-1 hover:border-dashed"
				>HQ only</button
			>
			<button
				onclick={() => pickOnly([])}
				class="cursor-pointer rounded-full border-2 border-black px-3 py-1 hover:border-dashed"
				>none</button
			>
		</div>
		<ul class="mb-4 flex min-h-40 flex-col gap-2 overflow-y-auto">
			{#each options as o (o.id)}
				<li>
					<label
						class="flex cursor-pointer items-center gap-3 rounded-xl border-2 p-2 {picked.has(o.id)
							? 'border-black'
							: 'border-gray-300'}"
					>
						<input
							type="checkbox"
							checked={picked.has(o.id)}
							onchange={() => toggle(o.id)}
							disabled={loading}
							class="h-5 w-5 shrink-0 cursor-pointer"
						/>
						<img
							loading="lazy"
							decoding="async"
							src={o.itemImage}
							alt=""
							class="h-10 w-10 shrink-0 rounded-lg border-2 border-black object-cover"
						/>
						<span class="min-w-0 flex-1">
							<span class="block truncate text-sm font-bold">{o.itemName}</span>
							<span class="block text-xs text-gray-500">
								#{o.id}{o.size ? ` • size ${o.size}` : ''}
							</span>
							{#if o.differentAddress}
								<span class="block text-xs font-bold text-yellow-700">different address</span>
							{/if}
						</span>
						<QuantityBadge quantity={o.quantity} />
						{#if o.hq}
							<span class="rounded-full bg-blue-100 px-2 py-0.5 text-xs font-bold text-blue-700"
								>HQ</span
							>
						{/if}
					</label>
				</li>
			{/each}
		</ul>
		<label for="fulfill-few-tracking" class="mb-1 block text-sm font-bold"
			>tracking link (optional)</label
		>
		<input
			id="fulfill-few-tracking"
			type="text"
			inputmode="url"
			placeholder="https://..."
			bind:value={tracking}
			disabled={loading}
			class="mb-3 w-full rounded-lg border-2 border-black px-3 py-2 text-sm font-bold placeholder:text-gray-400 focus:border-dashed focus:outline-none"
		/>
		<label for="fulfill-few-message" class="mb-1 block text-sm font-bold"
			>message to @{username} (optional)</label
		>
		<textarea
			id="fulfill-few-message"
			bind:value={message}
			disabled={loading || !hasSlack}
			rows="2"
			maxlength="1500"
			spellcheck="true"
			placeholder={hasSlack
				? 'e.g. your postcards are on the way, the rest ships separately!'
				: 'no slack account linked for this user'}
			class="mb-4 w-full shrink-0 rounded-lg border-2 border-black px-3 py-2 text-sm placeholder:text-gray-400 focus:border-dashed focus:outline-none disabled:opacity-50"
		></textarea>
		<div class="flex gap-3">
			<button
				onclick={close}
				disabled={loading}
				class="flex-1 cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
			>
				cancel
			</button>
			<button
				onclick={() =>
					onconfirm(pickedIds, message.trim() || savedMessage ? message.trim() : undefined)}
				disabled={loading || pickedIds.length === 0}
				class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black bg-green-500 px-4 py-2 font-bold text-white transition-all duration-200 hover:border-dashed hover:bg-green-600 disabled:cursor-not-allowed disabled:opacity-50"
			>
				<Check size={16} />
				{loading
					? 'fulfilling...'
					: `fulfill ${pickedIds.length} (${pickedItems > pickedIds.length ? `${pickedItems} items, ` : ''}1 DM)`}
			</button>
		</div>
	</div>
</div>
