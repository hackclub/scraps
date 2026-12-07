<script lang="ts">
	let { number, tooltip }: { number: number | string; tooltip: string } = $props();
</script>

<span class="group relative">
	<button type="button" class="cursor-help align-super text-[0.75em] leading-none hover:underline"
		>{number}</button
	>
	<span
		class="fixed inset-x-4 bottom-4 z-50 hidden rounded border-2 border-dashed border-black bg-white px-3 py-2 text-sm group-focus-within:block group-hover:block md:absolute md:inset-x-auto md:bottom-full md:left-1/2 md:z-10 md:mb-2 md:-translate-x-1/2 md:whitespace-nowrap"
	>
		{tooltip}
	</span>
</span>
