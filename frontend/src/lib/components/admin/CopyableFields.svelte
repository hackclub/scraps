<script lang="ts">
	import { showToast } from '$lib/stores';

	let { fields }: { fields: [label: string, value: string | null | undefined][] } = $props();

	async function copy(value: string) {
		try {
			await navigator.clipboard.writeText(value);
			showToast('Copied!', 'success');
		} catch {
			showToast("couldn't copy", 'error');
		}
	}
</script>

<div class="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1">
	{#each fields as [label, value] (label)}
		{#if value}
			<span class="font-bold text-gray-500">{label}</span>
			<span
				class="min-w-0 cursor-copy break-words hover:underline"
				role="button"
				tabindex="0"
				title="double-click to copy"
				ondblclick={() => copy(value)}
				onkeydown={(e) => e.key === 'Enter' && copy(value)}>{value}</span
			>
		{/if}
	{/each}
</div>
