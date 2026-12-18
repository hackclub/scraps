<script lang="ts">
	import { onMount } from 'svelte';
	import {
		Users,
		FolderKanban,
		Newspaper,
		ClipboardList,
		Clock,
		Hourglass,
		ShieldAlert,
		Coins,
		XCircle,
		ShoppingCart,
		DollarSign,
		Flame,
		Spool,
		Link,
		Compass
	} from '@lucide/svelte';
	import { getUser, requireLogin } from '$lib/auth-client';
	import { API_URL, serverConfig } from '$lib/config';
	import { t } from '$lib/i18n';
	import CaughtSnooping from '$lib/components/CaughtSnooping.svelte';
	import CommunityGoalForm from '$lib/components/admin/CommunityGoalForm.svelte';

	const SCRAPS_PER_HOUR = serverConfig.scrapsPerHour ?? 64;
	const DOLLARS_PER_HOUR = serverConfig.dollarsPerHour ?? 5;
	const SCRAPS_PER_DOLLAR = SCRAPS_PER_HOUR / DOLLARS_PER_HOUR;

	interface Economy {
		spent: number;
		held: number;
		inRefinery: number;
		total: number;
	}

	interface Stats {
		totalUsers: number;
		totalProjects: number;
		projectsInReview: number;
		totalHours: number;
		pendingHours: number;
		inProgressHours: number;
		economy?: Economy;
	}

	let stats = $state<Stats | null>(null);
	let loading = $state(true);
	let error = $state<string | null>(null);
	let isAdmin = $state(false);
	let blocked = $state(false);

	let exploreEnabled = $state(false);
	let exploreSaving = $state(false);
	let exploreError = $state<string | null>(null);

	async function loadSiteSettings() {
		try {
			const res = await fetch(`${API_URL}/admin/site-settings`, { credentials: 'include' });
			if (!res.ok) return;
			const data = await res.json();
			exploreEnabled = data.explore === true;
		} catch {
			exploreError = 'Failed to load site settings';
		}
	}

	async function toggleExplore() {
		exploreSaving = true;
		exploreError = null;
		try {
			const res = await fetch(`${API_URL}/admin/site-settings/explore`, {
				method: 'PUT',
				credentials: 'include',
				headers: { 'Content-Type': 'application/json' },
				body: JSON.stringify({ enabled: !exploreEnabled })
			});
			const data = await res.json();
			if (data.error) {
				exploreError = data.error;
			} else {
				exploreEnabled = data.explore === true;
			}
		} catch {
			exploreError = 'Failed to update explore setting';
		} finally {
			exploreSaving = false;
		}
	}

	let raffle = $state<{
		total: number;
		users: { id: number; username: string | null; avatar: string | null; tickets: number }[];
		weeks: Record<
			string,
			{
				drawAt: string;
				open: boolean;
				total: number;
				entries: { id: number; username: string | null; tickets: number; updatedAt: string }[];
			}
		>;
	} | null>(null);
	let raffleView = $state<'owned' | '1' | '2' | '3' | '4'>('1');
	let raffleWeek = $derived(raffle && raffleView !== 'owned' ? raffle.weeks[raffleView] : null);

	function currentRaffleWeek() {
		const weeks = ['1', '2', '3', '4'] as const;
		return weeks.find((w) => new Date(raffle?.weeks[w]?.drawAt ?? 0).getTime() > Date.now()) ?? '4';
	}

	async function loadRaffleTickets() {
		try {
			const res = await fetch(`${API_URL}/admin/raffle-tickets`, { credentials: 'include' });
			if (res.ok) {
				raffle = await res.json();
				raffleView = currentRaffleWeek();
			}
		} catch {
			raffle = null;
		}
	}

	onMount(async () => {
		const user = await getUser();
		if (!user) {
			requireLogin();
			return;
		}
		if (user.role !== 'admin' && user.role !== 'reviewer' && user.role !== 'creator') {
			blocked = true;
			return;
		}
		isAdmin = user.role === 'admin' || user.role === 'creator';
		if (isAdmin) {
			loadSiteSettings();
			loadRaffleTickets();
		}

		try {
			const response = await fetch(`${API_URL}/admin/stats`, {
				credentials: 'include'
			});
			if (!response.ok) throw new Error('Failed to fetch stats');
			stats = await response.json();
		} catch (e) {
			error = e instanceof Error ? e.message : 'Failed to load stats';
		} finally {
			loading = false;
		}
	});
</script>

<svelte:head>
	<title>{blocked ? 'you thought' : $t.admin.adminInfo} - scraps</title>
</svelte:head>

{#if blocked}
	<CaughtSnooping />
{:else}
	<div class="mx-auto max-w-4xl px-6 pt-24 pb-24 md:px-12">
		<h1 class="mb-2 text-4xl font-bold md:text-5xl">{$t.admin.adminInfo}</h1>
		<p class="mb-8 text-lg text-gray-600">{$t.admin.adminInfoSubtitle}</p>

		{#if loading}
			<div class="py-12 text-center text-gray-500">{$t.admin.loadingStats}</div>
		{:else if error}
			<div class="py-12 text-center text-red-600">{$t.common.error}: {error}</div>
		{:else if stats}
			<div class="grid grid-cols-1 gap-6 md:grid-cols-2">
				<div class="flex flex-col gap-6">
					<div class="flex flex-1 items-center gap-4 rounded-2xl border-4 border-black p-6">
						<div
							class="flex h-16 w-16 items-center justify-center rounded-full bg-black text-white"
						>
							<Users size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">total users</p>
							<p class="text-4xl font-bold">{stats.totalUsers.toLocaleString()}</p>
						</div>
					</div>

					<div class="flex flex-1 items-center gap-4 rounded-2xl border-4 border-black p-6">
						<div
							class="flex h-16 w-16 items-center justify-center rounded-full bg-black text-white"
						>
							<FolderKanban size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">total projects</p>
							<p class="text-4xl font-bold">{stats.totalProjects.toLocaleString()}</p>
						</div>
					</div>

					<div
						class="flex flex-1 items-center gap-4 rounded-2xl border-4 border-blue-500 bg-blue-50 p-6"
					>
						<div
							class="flex h-16 w-16 items-center justify-center rounded-full bg-blue-500 text-white"
						>
							<ClipboardList size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">projects in review</p>
							<p class="text-4xl font-bold text-blue-600">
								{(stats.projectsInReview ?? 0).toLocaleString()}
							</p>
						</div>
					</div>
				</div>

				<div class="flex flex-col gap-6">
					<div class="flex items-center gap-4 rounded-2xl border-4 border-black p-6">
						<div
							class="flex h-16 w-16 items-center justify-center rounded-full bg-black text-white"
						>
							<Clock size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">total shipped hours</p>
							<p class="text-4xl font-bold">{stats.totalHours.toLocaleString()}h</p>
						</div>
					</div>

					<div
						class="flex items-center gap-4 rounded-2xl border-4 border-yellow-500 bg-yellow-50 p-6"
					>
						<div
							class="flex h-16 w-16 items-center justify-center rounded-full bg-yellow-500 text-white"
						>
							<Hourglass size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">in progress hours</p>
							<p class="text-4xl font-bold text-yellow-600">
								{stats.inProgressHours.toLocaleString()}h
							</p>
						</div>
					</div>

					<div class="flex items-center gap-4 rounded-2xl border-4 border-blue-500 bg-blue-50 p-6">
						<div
							class="flex h-16 w-16 items-center justify-center rounded-full bg-blue-500 text-white"
						>
							<Hourglass size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">pending review hours</p>
							<p class="text-4xl font-bold text-blue-600">{stats.pendingHours.toLocaleString()}h</p>
						</div>
					</div>
				</div>
			</div>

			{#if stats.economy}
				<h2 class="mt-10 mb-6 text-2xl font-bold">scraps economy</h2>
				<div class="grid grid-cols-1 gap-6 md:grid-cols-2">
					<div
						class="flex items-center gap-4 rounded-2xl border-4 border-green-500 bg-green-50 p-6"
					>
						<div
							class="flex h-16 w-16 shrink-0 items-center justify-center rounded-full bg-green-600 text-white"
						>
							<DollarSign size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">shop cost per hour</p>
							<p class="text-4xl font-bold text-green-700">
								${(stats.totalHours > 0
									? stats.economy.spent / stats.totalHours / SCRAPS_PER_DOLLAR
									: 0
								).toFixed(2)}
							</p>
							<p class="text-xs text-gray-400">scraps spent ÷ shipped hours (in USD)</p>
						</div>
					</div>

					<div
						class="flex items-center gap-4 rounded-2xl border-4 border-green-500 bg-green-50 p-6"
					>
						<div
							class="flex h-16 w-16 shrink-0 items-center justify-center rounded-full bg-green-600 text-white"
						>
							<ShoppingCart size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">scraps spent</p>
							<p class="text-4xl font-bold text-green-700">
								{stats.economy.spent.toLocaleString()}
							</p>
							<p class="text-xs text-gray-400">
								shop + refinery, minus cancelled orders and refundable upgrades
							</p>
						</div>
					</div>

					<div class="flex items-center gap-4 rounded-2xl border-4 border-black p-6 md:col-span-2">
						<div
							class="flex h-16 w-16 shrink-0 items-center justify-center rounded-full bg-black text-white"
						>
							<Spool size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">scraps in the economy</p>
							<p class="text-4xl font-bold">{stats.economy.total.toLocaleString()}</p>
							<p class="text-xs text-gray-400">
								the two below added up, without admins and banned users
							</p>
						</div>
					</div>

					<div class="flex items-center gap-4 rounded-2xl border-4 border-black p-6">
						<div
							class="flex h-16 w-16 shrink-0 items-center justify-center rounded-full bg-black text-white"
						>
							<Coins size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">held as scraps</p>
							<p class="text-4xl font-bold">{stats.economy.held.toLocaleString()}</p>
							<p class="text-xs text-gray-400">sitting in user balances</p>
						</div>
					</div>

					<div class="flex items-center gap-4 rounded-2xl border-4 border-black p-6">
						<div
							class="flex h-16 w-16 shrink-0 items-center justify-center rounded-full bg-black text-white"
						>
							<Flame size={32} />
						</div>
						<div>
							<p class="text-sm font-bold text-gray-500">in the refinery</p>
							<p class="text-4xl font-bold">{stats.economy.inRefinery.toLocaleString()}</p>
							<p class="text-xs text-gray-400">upgrades users can still undo to get scraps back</p>
						</div>
					</div>
				</div>
			{/if}
		{/if}
	</div>

	{#if isAdmin}
		<div class="mx-auto max-w-4xl px-6 pb-24 md:px-12">
			<h2 class="mb-4 text-2xl font-bold">admin actions</h2>

			<div class="mb-6 rounded-2xl border-4 border-black p-6">
				<div class="mb-3 flex items-center justify-between">
					<h3 class="text-lg font-bold">raffle tickets</h3>
					<span class="text-sm text-gray-500"
						>{#if raffleWeek}{raffleWeek.total} placed by {raffleWeek.entries.length} people{:else if raffle}{raffle.total}
							owned{/if}</span
					>
				</div>
				<div class="mb-3 flex flex-wrap gap-2">
					{#each ['1', '2', '3', '4', 'owned'] as const as v (v)}
						<button
							class="cursor-pointer rounded-full border-2 border-black px-3 py-1 text-sm font-bold {raffleView ===
							v
								? 'bg-black text-white'
								: 'hover:bg-gray-100'}"
							onclick={() => (raffleView = v)}>{v === 'owned' ? 'owned' : `week ${v}`}</button
						>
					{/each}
				</div>
				{#if !raffle}
					<p class="text-sm text-gray-500">loading...</p>
				{:else if raffleWeek}
					<p class="mb-2 text-xs text-gray-500">
						draw {new Date(raffleWeek.drawAt).toLocaleString()} · {raffleWeek.open
							? 'open'
							: 'closed'}
					</p>
					{#if raffleWeek.entries.length === 0}
						<p class="text-sm text-gray-500">no tickets placed this week</p>
					{:else}
						<div class="max-h-80 overflow-y-auto">
							<table class="w-full text-sm">
								<thead>
									<tr class="border-b-2 border-black text-left">
										<th class="py-1">user</th>
										<th class="py-1 text-right">tickets</th>
										<th class="py-1 text-right">odds</th>
									</tr>
								</thead>
								<tbody>
									{#each raffleWeek.entries as e (e.id)}
										<tr class="border-b border-gray-200">
											<td class="py-1">
												<a href="/admin/users/{e.id}" class="hover:underline"
													>{e.username ?? `user #${e.id}`}</a
												>
											</td>
											<td class="py-1 text-right font-bold">{e.tickets}</td>
											<td class="py-1 text-right text-gray-500"
												>{((e.tickets / raffleWeek.total) * 100).toFixed(1)}%</td
											>
										</tr>
									{/each}
								</tbody>
							</table>
						</div>
					{/if}
				{:else if raffle.users.length === 0}
					<p class="text-sm text-gray-500">nobody has tickets yet</p>
				{:else}
					<div class="max-h-80 overflow-y-auto">
						<table class="w-full text-sm">
							<thead>
								<tr class="border-b-2 border-black text-left">
									<th class="py-1">user</th>
									<th class="py-1 text-right">tickets</th>
								</tr>
							</thead>
							<tbody>
								{#each raffle.users as u (u.id)}
									<tr class="border-b border-gray-200">
										<td class="py-1">
											<a href="/admin/users/{u.id}" class="hover:underline"
												>{u.username ?? `user #${u.id}`}</a
											>
										</td>
										<td class="py-1 text-right font-bold">{u.tickets}</td>
									</tr>
								{/each}
							</tbody>
						</table>
					</div>
				{/if}
			</div>

			<CommunityGoalForm />

			<div class="mb-6 rounded-2xl border-4 border-black p-6">
				<div class="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
					<div>
						<h3 class="flex items-center gap-2 text-lg font-bold">
							<Compass size={20} />
							explore page
						</h3>
						<p class="text-sm text-gray-500">
							{exploreEnabled
								? 'on: everyone with the link can browse shipped and in-review projects (not in the navbar)'
								: 'off: only admins can open /explore (not in the navbar)'}
						</p>
					</div>
					<button
						onclick={toggleExplore}
						disabled={exploreSaving}
						role="switch"
						aria-checked={exploreEnabled}
						aria-label="toggle explore page"
						class="relative h-9 w-16 shrink-0 cursor-pointer rounded-full border-4 border-black transition-all disabled:opacity-50 {exploreEnabled
							? 'bg-black'
							: 'bg-white'}"
					>
						<span
							class="absolute top-0.5 h-5 w-5 rounded-full transition-all {exploreEnabled
								? 'left-8 bg-white'
								: 'left-0.5 bg-black'}"
						></span>
					</button>
				</div>
				{#if exploreError}
					<div class="mt-4 rounded-lg bg-red-50 p-3 text-sm text-red-600">{exploreError}</div>
				{/if}
			</div>

			<a
				href="/admin/news"
				class="mb-6 flex items-center justify-between rounded-2xl border-4 border-black p-6 transition-all hover:border-dashed"
			>
				<div>
					<h3 class="flex items-center gap-2 text-lg font-bold">
						<Newspaper size={20} />
						news
					</h3>
					<p class="text-sm text-gray-500">write and edit the news users see</p>
				</div>
				<span class="text-xl font-bold">→</span>
			</a>

			<a
				href="/admin/budget"
				class="mb-6 flex items-center justify-between rounded-2xl border-4 border-black p-6 transition-all hover:border-dashed"
			>
				<div>
					<h3 class="flex items-center gap-2 text-lg font-bold">
						<DollarSign size={20} />
						budget
					</h3>
					<p class="text-sm text-gray-500">
						live $ per approved hour, review-queue what-if, spending by route, gachapon payouts
					</p>
				</div>
				<span class="text-xl font-bold">→</span>
			</a>

			<a
				href="/admin/allowlist"
				class="mb-6 flex items-center justify-between rounded-2xl border-4 border-black p-6 transition-all hover:border-dashed"
			>
				<div>
					<h3 class="flex items-center gap-2 text-lg font-bold">
						<ShieldAlert size={20} />
						whitelist
					</h3>
					<p class="text-sm text-gray-500">ignore this for now, not needed</p>
				</div>
				<span class="text-xl font-bold">→</span>
			</a>

			<a
				href="/admin/referrals"
				class="mb-6 flex items-center justify-between rounded-2xl border-4 border-black p-6 transition-all hover:border-dashed"
			>
				<div>
					<h3 class="flex items-center gap-2 text-lg font-bold">
						<Users size={20} />
						referrals
					</h3>
					<p class="text-sm text-gray-500">who invited whom, and whether the invitee verified</p>
				</div>
				<span class="text-xl font-bold">→</span>
			</a>

			<a
				href="/admin/sources"
				class="mb-6 flex items-center justify-between rounded-2xl border-4 border-black p-6 transition-all hover:border-dashed"
			>
				<div>
					<h3 class="flex items-center gap-2 text-lg font-bold">
						<Link size={20} />
						signup sources
					</h3>
					<p class="text-sm text-gray-500">
						make ?source= links for announcements and see how many signups each one brought in
					</p>
				</div>
				<span class="text-xl font-bold">→</span>
			</a>
		</div>
	{/if}
{/if}
