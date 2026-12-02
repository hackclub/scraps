<script lang="ts">
	import { Mail } from '@lucide/svelte';
	import { downloadLetterLabels, type LetterAddress } from '$lib/letterLabels';
	import { showToast } from '$lib/stores';

	let {
		address,
		name,
		class: className = ''
	}: { address: LetterAddress | null; name: string; class?: string } = $props();

	let generating = $state(false);

	async function generate() {
		if (!address || generating) return;
		generating = true;
		try {
			await downloadLetterLabels(
				[address],
				`scraps-letter-${name}-${new Date().toISOString().slice(0, 10)}.pdf`
			);
		} catch {
			showToast('failed to make the letter', 'error');
		} finally {
			generating = false;
		}
	}
</script>

<button
	onclick={generate}
	disabled={!address || generating}
	title={address ? 'download a printable letter label' : 'no address to print'}
	class="flex cursor-pointer items-center justify-center gap-1 rounded-full border-black font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50 {className}"
>
	<Mail size={14} />
	{generating ? 'making...' : 'letter (pdf)'}
</button>
