<script lang="ts">
	import type { Snippet } from 'svelte';
	import { Github, Globe, X } from '@lucide/svelte';
	import Markdown from '$lib/components/Markdown.svelte';
	import ProjectPlaceholder from '$lib/components/ProjectPlaceholder.svelte';
	import { safeUrl } from '$lib/safeUrl';
	import { formatHours } from '$lib/utils';
	import type { ShowntellEntry } from './types';

	let {
		project,
		error = null,
		onClose,
		children
	}: {
		project: ShowntellEntry;
		error?: string | null;
		onClose: () => void;
		children: Snippet;
	} = $props();

	let links = $derived([
		{ label: 'demo', icon: Globe, href: safeUrl(project.playableUrl) },
		{ label: 'repo', icon: Github, href: safeUrl(project.githubUrl) }
	]);

	function focusOnOpen(node: HTMLElement) {
		const previous = document.activeElement as HTMLElement | null;
		node.focus();
		return { destroy: () => previous?.focus() };
	}
</script>

<svelte:window onkeydown={(e) => e.key === 'Escape' && onClose()} />

<div
	class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
	onclick={(e) => e.target === e.currentTarget && onClose()}
	role="presentation"
>
	<div
		use:focusOnOpen
		role="dialog"
		aria-modal="true"
		aria-label={project.name}
		tabindex="-1"
		class="relative max-h-[85dvh] w-full max-w-sm overflow-y-auto rounded-2xl border-4 border-black bg-white outline-none"
	>
		<button
			onclick={onClose}
			aria-label="close"
			class="absolute top-3 right-3 z-10 cursor-pointer rounded-full border-4 border-black bg-white p-1 transition-all hover:border-dashed"
		>
			<X size={18} />
		</button>
		<div class="h-56 overflow-hidden border-b-4 border-black">
			{#if project.image}
				<img src={project.image} alt={project.name} class="h-full w-full object-cover" />
			{:else}
				<ProjectPlaceholder seed={project.id} />
			{/if}
		</div>
		<div class="p-6">
			<h2 class="text-2xl font-bold break-words">{project.name}</h2>
			<p class="mb-4 text-sm text-gray-500">
				by {project.username || 'anonymous'} · {formatHours(project.hours)}h
			</p>
			{#if project.description}
				<Markdown content={project.description} class="break-words text-gray-700" />
			{/if}
			<div class="mt-6 flex gap-3">
				{#each links as link (link.label)}
					{#if link.href}
						<a
							href={link.href}
							target="_blank"
							rel="noopener noreferrer"
							class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all hover:border-dashed"
						>
							<link.icon size={18} />
							{link.label}
						</a>
					{:else}
						<span
							class="flex flex-1 items-center justify-center gap-2 rounded-full border-4 border-dashed border-gray-300 px-4 py-2 font-bold text-gray-400"
						>
							<link.icon size={18} /> no {link.label}
						</span>
					{/if}
				{/each}
			</div>
			<div class="mt-3">{@render children()}</div>
			{#if error}
				<p class="mt-3 font-bold text-red-600" role="alert">{error}</p>
			{/if}
		</div>
	</div>
</div>
