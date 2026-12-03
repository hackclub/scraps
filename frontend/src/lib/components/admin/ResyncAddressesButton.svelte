<script lang="ts">
	import { RefreshCw } from '@lucide/svelte';
	import { API_URL } from '$lib/config';

	interface Person {
		id: number;
		username: string;
	}

	let { people, ondone }: { people: Person[]; ondone: () => void } = $props();

	let open = $state(false);
	let running = $state(false);
	let finished = $state(false);
	let done = $state(0);
	let total = $state(0);
	let updated = $state(0);
	let failures = $state<{ person: Person; error: string }[]>([]);

	async function resyncOne(person: Person) {
		try {
			const res = await fetch(`${API_URL}/admin/users/${person.id}/resync-orders`, {
				method: 'POST',
				credentials: 'include'
			});
			const data = await res.json().catch(() => ({}));
			if (!res.ok || data.error) {
				failures.push({ person, error: data.error || `failed (${res.status})` });
			} else {
				updated += data.updated;
			}
		} catch {
			failures.push({ person, error: 'failed to reach the server' });
		} finally {
			done += 1;
		}
	}

	async function run() {
		if (running) return;
		const queue = [...people];
		running = true;
		finished = false;
		done = 0;
		updated = 0;
		failures = [];
		total = queue.length;
		await Promise.all(
			Array.from({ length: 4 }, async () => {
				for (let person = queue.shift(); person; person = queue.shift()) await resyncOne(person);
			})
		);
		running = false;
		finished = true;
		ondone();
	}

	function show() {
		finished = false;
		open = true;
	}

	function close() {
		if (!running) open = false;
	}
</script>

<svelte:window onkeydown={(e) => open && e.key === 'Escape' && close()} />

<button
	onclick={show}
	disabled={people.length === 0}
	class="flex cursor-pointer items-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
>
	<RefreshCw size={18} /> resync addresses
</button>

{#if open}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && close()}
		onkeydown={() => {}}
		role="dialog"
		aria-modal="true"
		aria-labelledby="resync-title"
		tabindex="-1"
	>
		<div
			class="flex max-h-[90vh] w-full max-w-md flex-col overflow-y-auto rounded-2xl border-4 border-black bg-white p-6"
		>
			<h2 id="resync-title" class="mb-2 text-2xl font-bold">resync addresses</h2>
			{#if running}
				<p class="mb-4 font-bold">{done} of {total} people done, keep this page open...</p>
			{:else if finished}
				<p class="mb-3 font-bold">
					{updated} order{updated === 1 ? '' : 's'} updated, {failures.length} of {total} people skipped
				</p>
				{#if failures.length > 0}
					<ul class="mb-4 flex flex-col gap-1 text-sm">
						{#each failures as f (f.person.id)}
							<li>
								<a href="/admin/users/{f.person.id}" class="font-bold hover:underline"
									>@{f.person.username}</a
								>: {f.error}
							</li>
						{/each}
					</ul>
				{/if}
			{:else}
				<p class="mb-4 text-sm text-gray-600">
					gets the latest address of {people.length}
					{people.length === 1 ? 'person' : 'people'} from hack club auth and puts it on all their unfulfilled
					orders, HQ ones too. this replaces the address saved on those orders and can't be undone. fulfilled
					orders don't change.
				</p>
			{/if}
			<div class="flex gap-2">
				{#if !finished}
					<button
						onclick={run}
						disabled={running}
						class="cursor-pointer rounded-full border-4 border-black bg-black px-4 py-2 font-bold text-white hover:bg-gray-800 disabled:cursor-not-allowed disabled:opacity-50"
					>
						{running ? 'resyncing...' : 'resync all'}
					</button>
				{/if}
				<button
					onclick={close}
					disabled={running}
					class="cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
				>
					{finished ? 'done' : 'cancel'}
				</button>
			</div>
		</div>
	</div>
{/if}
