<script lang="ts">
	import { onMount } from 'svelte';
	import { SvelteSet } from 'svelte/reactivity';
	import { goto, replaceState } from '$app/navigation';
	import { page } from '$app/state';
	import {
		Check,
		X,
		Package,
		Clock,
		Truck,
		CheckCircle,
		XCircle,
		Search,
		Download,
		Square,
		SquareCheck,
		Mail
	} from '@lucide/svelte';
	import { getUser, requireLogin } from '$lib/auth-client';
	import { API_URL } from '$lib/config';
	import { showToast } from '$lib/stores';
	import { t } from '$lib/i18n';
	import { parseShippingAddress, type ShippingAddress } from '$lib/address';
	import { downloadLetterLabels } from '$lib/letterLabels';
	import ResyncAddressesButton from './ResyncAddressesButton.svelte';

	let { hq = false }: { hq?: boolean } = $props();

	interface Order {
		id: number;
		quantity: number;
		pricePerItem: number;
		totalPrice: number;
		status: string;
		orderType: string;
		size: string | null;
		notes: string | null;
		internalNotes: string | null;
		userNote: string | null;
		trackingNumber: string | null;
		isFulfilled: boolean;
		fulfilledAt: string | null;
		fulfilledByUsername: string | null;
		shippingAddress: string | null;
		phone: string | null;
		email: string | null;
		createdAt: string;
		itemId: number;
		itemName: string;
		itemImage: string;
		hq: boolean;
		userId: number;
		username: string;
		userAvatar: string | null;
		slackId: string | null;
		hackatimeBanned: boolean;
		currentAddress: ShippingAddress | null;
	}

	function formatName(addr: ShippingAddress): string {
		return `${addr.firstName} ${addr.lastName}`.trim();
	}

	interface User {
		id: number;
		role: string;
	}

	let user = $state<User | null>(null);
	let orders = $state<Order[]>([]);
	let peopleWithOpenOrders = $state<{ id: number; username: string }[]>([]);
	let loading = $state(true);
	let filter = $state<'all' | 'pending' | 'fulfilled' | 'cancelled'>('pending');
	let searchQuery = $state('');
	let filterItem = $state('');
	let filterRegion = $state<'' | 'us' | 'intl'>('');
	let hideConsolations = $state(false);
	let urlReady = $state(false);

	const LIST_URL_KEY = 'admin-orders-list-url';

	function loadFiltersFromUrl() {
		const p = page.url.searchParams;
		const f = p.get('filter');
		if (f === 'all' || f === 'pending' || f === 'fulfilled' || f === 'cancelled') filter = f;
		searchQuery = p.get('q') ?? '';
		filterItem = p.get('item') ?? '';
		const r = p.get('region');
		filterRegion = r === 'us' || r === 'intl' ? r : '';
		hideConsolations = p.get('noConsolations') === '1';
	}

	$effect(() => {
		const p = new URLSearchParams();
		if (filter !== 'pending') p.set('filter', filter);
		if (searchQuery) p.set('q', searchQuery);
		if (filterItem) p.set('item', filterItem);
		if (filterRegion) p.set('region', filterRegion);
		if (hideConsolations) p.set('noConsolations', '1');
		if (!urlReady) return;
		const qs = p.toString();
		const search = qs ? `?${qs}` : '';
		try {
			localStorage.setItem(LIST_URL_KEY, `${page.url.pathname}${search}`);
		} catch {}
		if (search !== page.url.search) {
			replaceState(`${page.url.pathname}${search}`, page.state);
		}
	});

	let selecting = $state(false);
	const selectedIds = new SvelteSet<number>();

	function stopSelecting() {
		selecting = false;
		selectedIds.clear();
	}

	function toggleSelected(id: number) {
		if (selectedIds.has(id)) selectedIds.delete(id);
		else selectedIds.add(id);
	}

	function csvCell(value: unknown): string {
		let v = value == null ? '' : String(value);
		if (/^[=@\t\r]/.test(v) || /^[+-](?![\d\s(])/.test(v)) v = `'${v}`;
		return /[",\n\r]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v;
	}

	function downloadCsv(table: unknown[][], filename: string) {
		const csv = table.map((r) => r.map(csvCell).join(',')).join('\r\n');
		const blob = new Blob(['﻿' + csv], { type: 'text/csv;charset=utf-8' });
		const url = URL.createObjectURL(blob);
		const link = document.createElement('a');
		link.href = url;
		link.download = filename;
		link.click();
		URL.revokeObjectURL(url);
	}

	function exportAllPending() {
		const nameOf = (a: ShippingAddress | null) =>
			`${a?.firstName ?? ''} ${a?.lastName ?? ''}`.trim();
		const rows = pendingOrders
			.map((o) => ({ o, a: o.currentAddress ?? parseShippingAddress(o.shippingAddress) }))
			.sort(
				(x, y) =>
					(nameOf(x.a) || x.o.username).localeCompare(nameOf(y.a) || y.o.username) ||
					x.o.userId - y.o.userId ||
					x.o.id - y.o.id
			);
		if (rows.length === 0) return;
		const columns: [string, (o: Order, a: ShippingAddress | null) => unknown][] = [
			['order id', (o) => o.id],
			['item', (o) => o.itemName],
			['size', (o) => o.size],
			['quantity', (o) => o.quantity],
			['full name', (_, a) => nameOf(a)],
			['username', (o) => o.username],
			['slack id', (o) => o.slackId],
			['email', (o) => o.email],
			['phone', (o, a) => a?.phone || o.phone],
			['address line 1', (_, a) => a?.address1],
			['address line 2', (_, a) => a?.address2],
			['city', (_, a) => a?.city],
			['state', (_, a) => a?.state],
			['postal code', (_, a) => a?.postalCode],
			['country', (_, a) => a?.country],
			['order type', (o) => o.orderType],
			['status', (o) => o.status],
			['ordered at', (o) => o.createdAt],
			['tracking link', (o) => o.trackingNumber],
			['order notes', (o) => o.notes],
			['internal notes', (o) => o.internalNotes],
			['note to user', (o) => o.userNote]
		];
		downloadCsv(
			[
				columns.map(([title]) => title),
				...rows.map(({ o, a }) => columns.map(([, get]) => get(o, a)))
			],
			`scraps-hq-orders-${new Date().toISOString().slice(0, 10)}.csv`
		);
		const missing = rows.filter(({ a }) => !a).length;
		showToast(
			missing > 0
				? `exported ${rows.length} orders (${missing} without an address)`
				: `exported ${rows.length} orders`,
			missing > 0 ? 'error' : 'success'
		);
	}

	interface Recipient {
		items: Map<string, number>;
		latest: Order;
		address: ShippingAddress | null;
	}

	function recipientsFor(ids: Iterable<number>): { orderCount: number; people: Recipient[] } {
		const idSet = new Set(ids);
		const chosen = orders
			.filter((o) => idSet.has(o.id))
			.sort((a, b) => new Date(a.createdAt).getTime() - new Date(b.createdAt).getTime());
		const byUser = new Map<number, Recipient>();
		for (const o of chosen) {
			const item = o.size ? `${o.itemName} (${o.size})` : o.itemName;
			const person = byUser.get(o.userId) ?? {
				items: new Map<string, number>(),
				latest: o,
				address: null
			};
			person.items.set(item, (person.items.get(item) ?? 0) + o.quantity);
			person.latest = o;
			byUser.set(o.userId, person);
		}
		const people = [...byUser.values()].map((p) => ({
			...p,
			address: p.latest.currentAddress ?? parseShippingAddress(p.latest.shippingAddress)
		}));
		const nameOf = (p: Recipient) =>
			p.address ? `${p.address.firstName ?? ''} ${p.address.lastName ?? ''}` : p.latest.username;
		people.sort((x, y) => nameOf(x).localeCompare(nameOf(y)));
		return { orderCount: chosen.length, people };
	}

	function exportCsv(ids: Iterable<number>) {
		const { orderCount, people } = recipientsFor(ids);
		if (orderCount === 0) return;
		const header = [
			'items',
			'total quantity',
			'full name',
			'first name',
			'last name',
			'email',
			'phone',
			'address line 1',
			'address line 2',
			'city',
			'state',
			'postal code',
			'country'
		];
		const missing = people.filter((p) => !p.address).length;
		const rows = people.map(({ items, latest: o, address: a }) => {
			const list = [...items.entries()]
				.sort(([x], [y]) => x.localeCompare(y))
				.map(([name, qty]) => `${qty}x ${name}`)
				.join('; ');
			const total = [...items.values()].reduce((sum, q) => sum + q, 0);
			return [
				list,
				total,
				`${a?.firstName ?? ''} ${a?.lastName ?? ''}`.trim(),
				a?.firstName,
				a?.lastName,
				o.email,
				a?.phone || o.phone,
				a?.address1,
				a?.address2,
				a?.city,
				a?.state,
				a?.postalCode,
				a?.country
			];
		});
		downloadCsv([header, ...rows], `scraps-orders-${new Date().toISOString().slice(0, 10)}.csv`);
		showToast(
			missing > 0
				? `exported ${orderCount} orders for ${people.length} people (${missing} without an address)`
				: `exported ${orderCount} orders for ${people.length} people`,
			missing > 0 ? 'error' : 'success'
		);
	}

	let generatingLabels = $state(false);

	let contextMenu = $state<{ x: number; y: number; ids: number[] } | null>(null);

	function openContextMenu(e: MouseEvent, id: number) {
		e.preventDefault();
		const ids = selecting && selectedIds.has(id) ? [...selectedIds] : [id];
		const menuW = 220;
		const menuH = 140;
		contextMenu = {
			x: Math.min(e.clientX, window.innerWidth - menuW - 8),
			y: Math.min(e.clientY, window.innerHeight - menuH - 8),
			ids
		};
	}

	function runMenuAction(action: (ids: number[]) => void) {
		if (!contextMenu) return;
		const ids = contextMenu.ids;
		contextMenu = null;
		action(ids);
	}

	async function generateLetterLabels(ids: Iterable<number>) {
		if (generatingLabels) return;
		const { people } = recipientsFor(ids);
		const addresses = people.map((p) => p.address).filter((a): a is ShippingAddress => !!a);
		const missing = people.length - addresses.length;
		if (addresses.length === 0) {
			showToast('none of the selected people have an address', 'error');
			return;
		}
		generatingLabels = true;
		try {
			await downloadLetterLabels(
				addresses,
				`scraps-letter-labels-${new Date().toISOString().slice(0, 10)}.pdf`
			);
			showToast(
				missing > 0
					? `${addresses.length} labels made, ${missing} skipped (no address)`
					: `${addresses.length} labels made`,
				missing > 0 ? 'error' : 'success'
			);
		} catch {
			showToast('failed to make letter labels', 'error');
		} finally {
			generatingLabels = false;
		}
	}

	function openOrder(e: MouseEvent, id: number) {
		const url = `/admin/orders/${id}`;
		if (e.ctrlKey || e.metaKey || e.shiftKey || e.button === 1) {
			e.preventDefault();
			window.open(url, '_blank');
			return;
		}
		if (e.button === 0) goto(url);
	}

	let uniqueItems = $derived(
		[...new Map(orders.map((o) => [o.itemName, o.itemName])).values()].sort()
	);

	function lettersOnly(text: string) {
		return text.toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
	}

	function isInactive(o: Order) {
		return o.status === 'cancelled' || o.status === 'deleted';
	}

	let activeOrders = $derived(orders.filter((o) => !isInactive(o) && !o.hackatimeBanned));
	let pendingOrders = $derived(activeOrders.filter((o) => !o.isFulfilled));
	let cancelledOrders = $derived(orders.filter((o) => isInactive(o) && !o.hackatimeBanned));

	let filteredOrders = $derived.by(() => {
		let result =
			filter === 'cancelled'
				? cancelledOrders
				: filter === 'all'
					? activeOrders
					: filter === 'pending'
						? activeOrders.filter((o) => !o.isFulfilled)
						: activeOrders.filter((o) => o.isFulfilled);

		if (filterItem) {
			result = result.filter((o) => o.itemName === filterItem);
		}

		if (filterRegion) {
			result = result.filter((o) => {
				const addr = parseShippingAddress(o.shippingAddress);
				const country = addr?.country?.toLowerCase().trim() ?? '';
				const isUS =
					country === 'us' ||
					country === 'usa' ||
					country === 'united states' ||
					country === 'united states of america';
				return filterRegion === 'us' ? isUS : !isUS;
			});
		}

		if (searchQuery.trim()) {
			const q = searchQuery.trim().toLowerCase();
			const itemQuery = lettersOnly(q);
			result = result.filter((o) => {
				if (String(o.id).includes(q)) return true;
				if (itemQuery && lettersOnly(o.itemName).includes(itemQuery)) return true;
				if (o.username.toLowerCase().includes(q)) return true;
				if (o.slackId && o.slackId.toLowerCase().includes(q)) return true;
				const addr = parseShippingAddress(o.shippingAddress);
				if (addr) {
					const fullName = formatName(addr).toLowerCase();
					if (fullName.includes(q)) return true;
				}
				return false;
			});
		}

		if (hideConsolations) {
			result = result.filter((o) => o.orderType !== 'consolation');
		}

		return [...result].sort(
			(a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime()
		);
	});

	let allShownSelected = $derived(
		filteredOrders.length > 0 && filteredOrders.every((o) => selectedIds.has(o.id))
	);

	function toggleAllShown() {
		if (allShownSelected) filteredOrders.forEach((o) => selectedIds.delete(o.id));
		else filteredOrders.forEach((o) => selectedIds.add(o.id));
	}

	onMount(async () => {
		loadFiltersFromUrl();
		urlReady = true;
		user = await getUser();
		if (!user) {
			requireLogin();
			return;
		}
		if (user.role !== 'admin' && user.role !== 'creator') {
			goto('/dashboard');
			return;
		}

		await fetchOrders();
	});

	async function fetchOrders() {
		loading = true;
		try {
			const response = await fetch(`${API_URL}/admin/orders`, {
				credentials: 'include'
			});
			if (response.ok) {
				const all: Order[] = await response.json();
				orders = all.filter((o) => o.hq === hq);
				peopleWithOpenOrders = [
					...new Map(
						all
							.filter((o) => !o.isFulfilled && !isInactive(o))
							.map((o) => [o.userId, { id: o.userId, username: o.username }])
					).values()
				];
			} else {
				showToast('failed to load orders', 'error');
			}
		} catch (_e) {
			showToast('failed to load orders', 'error');
		} finally {
			loading = false;
		}
	}

	function formatDate(dateString: string) {
		return new Date(dateString).toLocaleDateString('en-US', {
			month: 'short',
			day: 'numeric',
			year: 'numeric',
			hour: '2-digit',
			minute: '2-digit'
		});
	}

	function getStatusIcon(status: string) {
		switch (status) {
			case 'pending':
				return Clock;
			case 'processing':
				return Package;
			case 'shipped':
				return Truck;
			case 'delivered':
				return CheckCircle;
			case 'cancelled':
				return XCircle;
			default:
				return Clock;
		}
	}

	function getStatusColor(status: string) {
		switch (status) {
			case 'pending':
				return 'bg-yellow-100 text-yellow-700 border-yellow-600';
			case 'processing':
				return 'bg-blue-100 text-blue-700 border-blue-600';
			case 'shipped':
				return 'bg-purple-100 text-purple-700 border-purple-600';
			case 'delivered':
				return 'bg-green-100 text-green-700 border-green-600';
			case 'cancelled':
				return 'bg-red-100 text-red-700 border-red-600';
			default:
				return 'bg-gray-100 text-gray-700 border-gray-600';
		}
	}
</script>

<svelte:head>
	<title>{hq ? 'HQ ' : ''}{$t.nav.orders} - {$t.nav.admin} - scraps</title>
</svelte:head>

<div class="mx-auto max-w-5xl px-6 pt-24 pb-24 md:px-12">
	<div class="mb-8 flex items-center justify-between">
		<div>
			<h1 class="mb-2 text-4xl font-bold md:text-5xl">{hq ? 'HQ ' : ''}{$t.nav.orders}</h1>
			<p class="text-lg text-gray-600">
				{hq ? 'items that get packed and sent from HQ' : $t.admin.manageOrdersAndFulfillment}
			</p>
			<a
				href={hq ? '/admin/orders' : '/admin/orders/hq'}
				class="mt-2 inline-block font-bold hover:underline"
			>
				{hq ? '← other orders' : 'HQ orders →'}
			</a>
		</div>
		{#if !selecting}
			<div class="flex flex-wrap justify-end gap-2">
				<ResyncAddressesButton people={peopleWithOpenOrders} ondone={fetchOrders} />
				{#if hq}
					<button
						onclick={exportAllPending}
						disabled={pendingOrders.length === 0}
						class="flex cursor-pointer items-center gap-2 rounded-full border-4 border-black bg-black px-4 py-2 font-bold text-white transition-all duration-200 hover:bg-gray-800 disabled:cursor-not-allowed disabled:opacity-50"
					>
						<Download size={18} />
						export as csv ({pendingOrders.length})
					</button>
				{/if}
				<button
					onclick={() => (selecting = true)}
					class="flex cursor-pointer items-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed"
				>
					{#if hq}<SquareCheck size={18} /> select{:else}<Download size={18} /> export{/if}
				</button>
			</div>
		{/if}
	</div>

	{#if selecting}
		<div
			class="sticky top-20 z-10 mb-6 flex flex-wrap items-center gap-3 rounded-2xl border-4 border-black bg-yellow-50 p-3"
		>
			<span class="font-bold">{selectedIds.size} selected</span>
			<button
				onclick={toggleAllShown}
				disabled={filteredOrders.length === 0}
				class="cursor-pointer rounded-full border-2 border-black px-3 py-1 text-sm font-bold hover:border-dashed disabled:opacity-50"
			>
				{allShownSelected ? 'unselect' : 'select'} all shown ({filteredOrders.length})
			</button>
			{#if selectedIds.size > 0}
				<button
					onclick={() => selectedIds.clear()}
					class="cursor-pointer rounded-full border-2 border-black px-3 py-1 text-sm font-bold hover:border-dashed"
				>
					clear
				</button>
			{/if}
			<div class="ml-auto flex gap-2">
				<button
					onclick={() => exportCsv(selectedIds)}
					disabled={selectedIds.size === 0}
					class="flex cursor-pointer items-center gap-2 rounded-full bg-black px-4 py-1.5 text-sm font-bold text-white hover:bg-gray-800 disabled:cursor-not-allowed disabled:opacity-50"
				>
					<Download size={16} />
					download csv
				</button>
				<button
					onclick={() => generateLetterLabels(selectedIds)}
					disabled={selectedIds.size === 0 || generatingLabels}
					class="flex cursor-pointer items-center gap-2 rounded-full bg-black px-4 py-1.5 text-sm font-bold text-white hover:bg-gray-800 disabled:cursor-not-allowed disabled:opacity-50"
				>
					<Mail size={16} />
					{generatingLabels ? 'making labels...' : 'letter labels (pdf)'}
				</button>
				<button
					onclick={stopSelecting}
					class="cursor-pointer rounded-full border-2 border-black px-3 py-1.5 text-sm font-bold hover:border-dashed"
				>
					done
				</button>
			</div>
		</div>
	{/if}

	<!-- Filter tabs -->
	<div class="mb-6 flex flex-wrap items-center justify-between gap-4">
		<div class="flex gap-2">
			<button
				onclick={() => (filter = 'pending')}
				class="cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 {filter ===
				'pending'
					? 'bg-black text-white'
					: 'hover:border-dashed'}"
			>
				{$t.admin.pending} ({activeOrders.filter((o) => !o.isFulfilled).length})
			</button>
			<button
				onclick={() => (filter = 'fulfilled')}
				class="cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 {filter ===
				'fulfilled'
					? 'bg-black text-white'
					: 'hover:border-dashed'}"
			>
				{$t.admin.fulfilled} ({activeOrders.filter((o) => o.isFulfilled).length})
			</button>
			<button
				onclick={() => (filter = 'all')}
				class="cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 {filter ===
				'all'
					? 'bg-black text-white'
					: 'hover:border-dashed'}"
			>
				{$t.admin.all} ({activeOrders.length})
			</button>
			{#if cancelledOrders.length > 0}
				<button
					onclick={() => (filter = 'cancelled')}
					class="cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 {filter ===
					'cancelled'
						? 'bg-black text-white'
						: 'hover:border-dashed'}"
				>
					cancelled ({cancelledOrders.length})
				</button>
			{/if}
		</div>

		<!-- Search and Date Filters -->
		<div class="flex flex-wrap items-end gap-3">
			<div class="relative flex-1" style="min-width: 200px;">
				<Search size={18} class="absolute top-1/2 left-4 -translate-y-1/2 text-gray-400" />
				<input
					type="text"
					placeholder="search by item, order #, name, or slack id..."
					bind:value={searchQuery}
					class="w-full rounded-full border-4 border-black py-2 pr-4 pl-10 font-bold transition-all duration-200 placeholder:text-gray-400 focus:border-dashed focus:ring-0 focus:outline-none"
				/>
			</div>
			<div class="flex flex-col">
				<label for="filter-item" class="mb-1 text-xs font-bold text-gray-500 uppercase">item</label>
				<select
					id="filter-item"
					bind:value={filterItem}
					class="cursor-pointer rounded-xl border-4 border-black px-3 py-2 font-bold transition-all duration-200 focus:border-dashed focus:outline-none {filterItem
						? 'bg-black text-white'
						: ''}"
				>
					<option value="">all items</option>
					{#each uniqueItems as item}
						<option value={item}>{item}</option>
					{/each}
				</select>
			</div>
			<div class="flex flex-col">
				<label for="filter-region" class="mb-1 text-xs font-bold text-gray-500 uppercase"
					>region</label
				>
				<select
					id="filter-region"
					bind:value={filterRegion}
					class="cursor-pointer rounded-xl border-4 border-black px-3 py-2 font-bold transition-all duration-200 focus:border-dashed focus:outline-none {filterRegion
						? 'bg-black text-white'
						: ''}"
				>
					<option value="">all regions</option>
					<option value="us">US only</option>
					<option value="intl">non-US</option>
				</select>
			</div>
			<div class="flex items-end gap-2">
				<button
					onclick={() => (hideConsolations = !hideConsolations)}
					class="cursor-pointer rounded-xl border-4 border-black px-3 py-2 font-bold transition-all duration-200 {hideConsolations
						? 'bg-black text-white'
						: 'hover:border-dashed'}"
				>
					hide consolations
				</button>
				{#if filterItem || filterRegion || hideConsolations}
					<button
						onclick={() => {
							filterItem = '';
							filterRegion = '';
							hideConsolations = false;
						}}
						class="cursor-pointer rounded-xl border-4 border-black px-3 py-2 font-bold transition-all duration-200 hover:border-dashed"
						title="clear filters"
					>
						<X size={18} />
					</button>
				{/if}
			</div>
		</div>
	</div>

	{#if loading}
		<div class="py-12 text-center text-gray-500">{$t.common.loading}</div>
	{:else if filteredOrders.length === 0}
		<div class="py-12 text-center text-gray-500">no orders found</div>
	{:else}
		<div class="flex flex-col gap-3">
			{#each filteredOrders as order}
				{@const StatusIcon = getStatusIcon(order.status)}
				<button
					onclick={(e) => (selecting ? toggleSelected(order.id) : openOrder(e, order.id))}
					onauxclick={(e) => openOrder(e, order.id)}
					oncontextmenu={(e) => openContextMenu(e, order.id)}
					aria-pressed={selecting ? selectedIds.has(order.id) : undefined}
					class="flex w-full cursor-pointer items-center gap-4 rounded-2xl border-4 p-4 text-left transition-colors hover:bg-black/5 {selecting &&
					selectedIds.has(order.id)
						? 'border-dashed border-black bg-yellow-50'
						: order.isFulfilled
							? 'border-black bg-green-50'
							: 'border-black bg-white'}"
				>
					{#if selecting}
						{#if selectedIds.has(order.id)}
							<SquareCheck size={24} class="shrink-0" />
						{:else}
							<Square size={24} class="shrink-0 text-gray-400" />
						{/if}
					{/if}
					<img
						loading="lazy"
						decoding="async"
						src={order.itemImage}
						alt={order.itemName}
						class="h-14 w-14 shrink-0 rounded-lg border-2 border-black object-cover"
					/>

					<div class="min-w-0 flex-1">
						<p class="truncate text-lg font-bold">
							{order.itemName}{order.size ? ` · ${order.size}` : ''}
						</p>
						<div class="flex items-center gap-1.5 text-sm text-gray-500">
							{#if order.userAvatar}
								<img src={order.userAvatar} alt="" class="h-5 w-5 rounded-full object-cover" />
							{:else}
								<div
									class="flex h-5 w-5 items-center justify-center rounded-full bg-gray-200 text-[10px] font-bold text-gray-500"
								>
									{order.username[0]?.toUpperCase()}
								</div>
							{/if}
							<a
								href="/admin/users/{order.userId}"
								onclick={(e) => e.stopPropagation()}
								onauxclick={(e) => e.stopPropagation()}
								class="truncate hover:text-black hover:underline"
							>
								@{order.username}
							</a>
						</div>
					</div>

					<div class="flex shrink-0 flex-col items-end gap-1.5">
						<div class="flex items-center gap-2">
							<span
								class="inline-flex items-center gap-1 rounded-full border-2 px-2 py-0.5 text-xs font-bold {getStatusColor(
									order.status
								)}"
							>
								<StatusIcon size={12} />
								{order.status}
							</span>
							{#if order.isFulfilled}
								<span
									class="inline-flex items-center gap-1 rounded-full border-2 border-green-600 bg-green-100 px-2 py-0.5 text-xs font-bold text-green-700"
								>
									<Check size={12} />
									fulfilled
								</span>
							{/if}
						</div>
						<span class="text-xs text-gray-400"
							>order #{order.id} • {formatDate(order.createdAt)}</span
						>
						{#if order.isFulfilled && (order.fulfilledByUsername || order.fulfilledAt)}
							<span class="text-xs text-green-700"
								>fulfilled{order.fulfilledByUsername
									? ` by @${order.fulfilledByUsername}`
									: ''}{order.fulfilledAt ? ` on ${formatDate(order.fulfilledAt)}` : ''}</span
							>
						{/if}
					</div>
				</button>
			{/each}
		</div>
	{/if}
</div>

<svelte:window
	onclick={() => (contextMenu = null)}
	onscroll={() => (contextMenu = null)}
	onresize={() => (contextMenu = null)}
	onkeydown={(e) => {
		if (e.key === 'Escape') contextMenu = null;
	}}
/>

{#if contextMenu}
	<div
		role="menu"
		tabindex="-1"
		class="fixed z-50 w-56 overflow-hidden rounded-xl border-4 border-black bg-white text-sm font-bold"
		style="left: {contextMenu.x}px; top: {contextMenu.y}px"
		onclick={(e) => e.stopPropagation()}
		onkeydown={() => {}}
		oncontextmenu={(e) => e.preventDefault()}
	>
		<p class="border-b-2 border-black px-3 py-1.5 text-xs text-gray-500">
			{contextMenu.ids.length === 1
				? `order #${contextMenu.ids[0]}`
				: `${contextMenu.ids.length} selected orders`}
		</p>
		<button
			role="menuitem"
			onclick={() => runMenuAction((ids) => exportCsv(ids))}
			class="flex w-full cursor-pointer items-center gap-2 px-3 py-2 text-left hover:bg-black/5"
		>
			<Download size={14} /> export csv
		</button>
		<button
			role="menuitem"
			disabled={generatingLabels}
			onclick={() => runMenuAction((ids) => generateLetterLabels(ids))}
			class="flex w-full cursor-pointer items-center gap-2 px-3 py-2 text-left hover:bg-black/5 disabled:opacity-50"
		>
			<Mail size={14} /> letter label (pdf)
		</button>
		{#if contextMenu.ids.length === 1}
			<button
				role="menuitem"
				onclick={() => runMenuAction((ids) => window.open(`/admin/orders/${ids[0]}`, '_blank'))}
				class="flex w-full cursor-pointer items-center gap-2 px-3 py-2 text-left hover:bg-black/5"
			>
				<Package size={14} /> open in new tab
			</button>
		{/if}
	</div>
{/if}

<style>
	@keyframes float {
		0%,
		100% {
			transform: translateY(0);
		}
		50% {
			transform: translateY(-6px);
		}
	}
</style>
