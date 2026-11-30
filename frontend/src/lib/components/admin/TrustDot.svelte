<script lang="ts">
	export type TrustLevel = 'blue' | 'green' | 'yellow' | 'red';

	let { level }: { level: TrustLevel | null } = $props();

	const STYLES: Record<TrustLevel, { dot: string; label: string }> = {
		blue: { dot: 'bg-blue-500', label: 'regular' },
		green: { dot: 'bg-green-500', label: 'trusted' },
		yellow: { dot: 'bg-yellow-400', label: 'suspected' },
		red: { dot: 'bg-red-600', label: 'banned' }
	};

	let style = $derived(level ? STYLES[level] : null);
</script>

<span
	class="inline-flex items-center gap-1.5 rounded-full border-2 border-black px-2 py-0.5 text-xs font-bold"
	title="hackatime trust level"
>
	<span class="h-3 w-3 shrink-0 rounded-full border border-black {style?.dot ?? 'bg-gray-300'}"
	></span>
	{style?.label ?? 'not on hackatime'}
</span>
