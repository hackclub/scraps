<script lang="ts">
	import { onMount } from 'svelte';
	import { goto } from '$app/navigation';
	import { getUser, requireLogin } from '$lib/auth-client';

	let { children } = $props();

	let allowed = $state(false);

	onMount(async () => {
		const user = await getUser();
		if (!user) {
			requireLogin();
			return;
		}
		if (user.role !== 'admin') {
			goto('/dashboard');
			return;
		}
		allowed = true;
	});
</script>

{#if allowed}
	{@render children()}
{/if}
