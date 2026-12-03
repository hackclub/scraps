<script lang="ts">
	let { quantity }: { quantity: number } = $props();
</script>

{#if quantity > 1}
	<span
		class="inline-block shrink-0 rounded-full border-2 border-black bg-yellow-300 px-2 py-0.5 text-sm leading-none font-bold whitespace-nowrap text-black"
		title="send {quantity} of this item"
	>
		×{quantity}
	</span>
{/if}
