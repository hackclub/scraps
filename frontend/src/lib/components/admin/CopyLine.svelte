<script lang="ts">
	import { Copy } from '@lucide/svelte';
	import { showToast } from '$lib/stores';

	let { value }: { value: string } = $props();

	async function copy() {
		try {
			await navigator.clipboard.writeText(value);
			showToast('Copied!', 'success');
		} catch {
			showToast("couldn't copy", 'error');
		}
	}
</script>

{#if value}
	<div class="mt-3 flex items-start gap-2 rounded-lg border-2 border-dashed border-gray-300 p-2">
		<span class="min-w-0 flex-1 text-xs break-words select-all">{value}</span>
		<button
			onclick={copy}
			title="copy all in one line"
			aria-label="copy all in one line"
			class="shrink-0 cursor-pointer rounded-full border-2 border-black p-1 transition-all hover:border-dashed"
		>
			<Copy size={14} />
		</button>
	</div>
{/if}
