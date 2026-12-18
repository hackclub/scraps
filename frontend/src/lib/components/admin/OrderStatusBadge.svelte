<script lang="ts">
	import { Clock, Package, Truck, CheckCircle, XCircle } from '@lucide/svelte';

	let { status, isFulfilled }: { status: string; isFulfilled: boolean } = $props();

	const STYLES: Record<string, { icon: typeof Clock; color: string }> = {
		pending: { icon: Clock, color: 'bg-yellow-100 text-yellow-700 border-yellow-600' },
		processing: { icon: Package, color: 'bg-blue-100 text-blue-700 border-blue-600' },
		shipped: { icon: Truck, color: 'bg-purple-100 text-purple-700 border-purple-600' },
		delivered: { icon: CheckCircle, color: 'bg-green-100 text-green-700 border-green-600' },
		cancelled: { icon: XCircle, color: 'bg-red-100 text-red-700 border-red-600' }
	};

	let style = $derived(
		STYLES[status] ?? { icon: Clock, color: 'bg-gray-100 text-gray-700 border-gray-600' }
	);
	let hidden = $derived(isFulfilled && (status === 'pending' || status === 'processing'));
</script>

{#if !hidden}
	<span
		class="inline-flex items-center gap-1 rounded-full border-2 px-2 py-0.5 text-xs font-bold {style.color}"
	>
		<style.icon size={12} />
		{status}
	</span>
{/if}
