<script lang="ts">
	import { onMount, onDestroy } from 'svelte';
	import { fade } from 'svelte/transition';
	import ShopItemModal from '$lib/components/ShopItemModal.svelte';
	import AddressSelectModal from '$lib/components/AddressSelectModal.svelte';
	import GachaponPull from '$lib/components/GachaponPull.svelte';
	import GachaponDetailModal from '$lib/components/GachaponDetailModal.svelte';
	import SuggestItemButton from '$lib/components/SuggestItemButton.svelte';
	import { API_URL } from '$lib/config';
	import { getUser } from '$lib/auth-client';
	import {
		Spool,
		PackageCheck,
		Sparkles,
		Bookmark,
		GripVertical,
		X,
		PackageOpen,
		HelpCircle
	} from '@lucide/svelte';
	import { shopLoading, fetchShopItems, showToast, type ShopItem } from '$lib/stores';
	import { t } from '$lib/i18n';
	import { isInfiniteStock } from '$lib/utils';

	function getItemRollCost(item: ShopItem): number {
		// Prefer the server-provided displayRollCost (authoritative) when available.
		// Fallback to a local computation that mirrors server logic exactly.
		if (item.displayRollCost != null && Number.isFinite(item.displayRollCost)) {
			return item.displayRollCost;
		}
		let baseCost: number;
		if (item.rollCostOverride != null && item.rollCostOverride > 0) {
			baseCost = item.rollCostOverride;
		} else {
			baseCost = Math.max(1, Math.round(item.price * (item.baseProbability / 100)));
		}
		const perRoll = item.perRollMultiplier ?? 0.05;
		return Math.round(baseCost * (1 + perRoll * (item.rollCount || 0)));
	}

	let selectedItem = $state<ShopItem | null>(null);
	let winningOrderId = $state<number | null>(null);
	let winningItemName = $state<string | null>(null);
	let pendingOrders = $state<{ orderId: number; itemName: string }[]>([]);

	interface ConsolationCredit {
		id: number;
		itemName: string;
		itemImage: string | null;
		createdAt: string;
	}

	let consolationCredits = $state<ConsolationCredit[]>([]);
	let consolationPromptId = $state<number | null>(null);
	let consolationRolled = $state<number | null>(null);
	let consolationNeeded = $state<number | null>(null);
	let claimingConsolation = $state(false);
	let consolationReveal = $state<{
		orderId: number;
		itemName: string;
		itemImage: string | null;
	} | null>(null);

	async function fetchConsolationCredits() {
		try {
			const res = await fetch(`${API_URL}/shop/consolation`, { credentials: 'include' });
			if (res.ok) {
				const data = await res.json();
				consolationCredits = Array.isArray(data) ? data : [];
			}
		} catch (e) {
			console.error('Failed to load consolation rolls:', e);
		}
	}

	async function claimConsolation(id: number) {
		claimingConsolation = true;
		try {
			const res = await fetch(`${API_URL}/shop/consolation/${id}/claim`, {
				method: 'POST',
				credentials: 'include'
			});
			const data = await res.json();
			if (res.ok && data.success) {
				consolationPromptId = null;
				consolationRolled = null;
				consolationNeeded = null;
				consolationReveal = {
					orderId: data.order.id,
					itemName: data.order.itemName,
					itemImage: data.order.itemImage ?? null
				};
			} else {
				showToast(data.error || 'could not use that consolation roll', 'error');
			}
		} catch (e) {
			console.error('Failed to claim consolation roll:', e);
			showToast('could not use that consolation roll', 'error');
		} finally {
			claimingConsolation = false;
			fetchConsolationCredits();
		}
	}

	function dismissConsolationPrompt() {
		consolationPromptId = null;
		consolationRolled = null;
		consolationNeeded = null;
	}

	function finishConsolationReveal() {
		if (!consolationReveal) return;
		winningItemName = consolationReveal.itemName;
		winningOrderId = consolationReveal.orderId;
		consolationReveal = null;
	}

	interface Gachapon {
		id: number;
		name: string;
		description: string | null;
		image: string | null;
		price: number;
		items: { id: number; name: string; image: string; count: number; pullChance: number }[];
	}

	let gachapons = $state<Gachapon[]>([]);
	let gachaponsLoading = $state(true);
	let pullingGachaponId = $state<number | null>(null);
	let detailGachapon = $state<Gachapon | null>(null);

	let pullReveal = $state<{
		orderId: number;
		itemName: string;
		itemImage: string | null;
		gachaponName: string;
	} | null>(null);

	async function fetchGachapons() {
		gachaponsLoading = true;
		try {
			const res = await fetch(`${API_URL}/shop/gachapons`, { credentials: 'include' });
			if (res.ok) gachapons = await res.json();
		} catch (e) {
			console.error('Failed to load gachapons:', e);
		} finally {
			gachaponsLoading = false;
		}
	}

	async function pullGachapon(gachapon: Gachapon) {
		pullingGachaponId = gachapon.id;
		try {
			const res = await fetch(`${API_URL}/shop/gachapons/${gachapon.id}/purchase`, {
				method: 'POST',
				credentials: 'include'
			});
			const data = await res.json();
			if (res.ok && data.success) {
				pullReveal = {
					orderId: data.order.id,
					itemName: data.order.itemName,
					itemImage: data.order.itemImage ?? null,
					gachaponName: gachapon.name
				};
			} else {
				showToast(data.error || 'could not pull that gachapon', 'error');
			}
		} catch (e) {
			console.error('Failed to pull gachapon:', e);
			showToast('could not pull that gachapon', 'error');
		} finally {
			pullingGachaponId = null;
		}
	}

	function finishPullReveal() {
		if (!pullReveal) return;
		winningItemName = pullReveal.itemName;
		winningOrderId = pullReveal.orderId;
		pullReveal = null;
		detailGachapon = null;
	}

	let dailyDate = $state('');
	let dailyResetsAt = $state<number | null>(null);
	let now = $state(Date.now());
	let clock: ReturnType<typeof setInterval> | undefined;
	let resetIn = $derived.by(() => {
		if (dailyResetsAt === null) return null;
		const ms = Math.max(0, dailyResetsAt - now);
		const h = Math.floor(ms / 3_600_000);
		const m = Math.floor((ms % 3_600_000) / 60_000);
		const sec = Math.floor((ms % 60_000) / 1000);
		return `${h}h ${String(m).padStart(2, '0')}m ${String(sec).padStart(2, '0')}s`;
	});
	let resetRefetched = false;
	let dailyItems = $state<ShopItem[]>([]);
	let dailyLoading = $state(true);
	let revealed = $state(false);

	let retainedItems = $state<ShopItem[]>([]);
	let retainedCap = $state(2);
	let retainedLoading = $state(true);
	let draggingId = $state<number | null>(null);
	let dropHover = $state(false);

	let visibleDailyItems = $derived(
		dailyItems.filter((d) => !retainedItems.some((r) => r.id === d.id))
	);

	function seenKey(date: string) {
		return `shop-daily-seen:${date}`;
	}

	async function fetchDaily() {
		dailyLoading = true;
		try {
			const res = await fetch(`${API_URL}/shop/daily`, { credentials: 'include' });
			if (res.ok) {
				const data = await res.json();
				dailyDate = data.date;
				dailyResetsAt = data.resetsAt ? new Date(data.resetsAt).getTime() : null;
				resetRefetched = false;
				dailyItems = data.items ?? [];
				try {
					revealed = localStorage.getItem(seenKey(dailyDate)) === '1';
				} catch (_e) {
					revealed = false;
				}
			}
		} catch (e) {
			console.error('Failed to load daily items:', e);
		} finally {
			dailyLoading = false;
		}
	}

	async function fetchRetained() {
		retainedLoading = true;
		try {
			const res = await fetch(`${API_URL}/shop/retained`, { credentials: 'include' });
			if (res.ok) {
				const data = await res.json();
				retainedCap = data.cap ?? 2;
				retainedItems = data.items ?? [];
			}
		} catch (e) {
			console.error('Failed to load retained items:', e);
		} finally {
			retainedLoading = false;
		}
	}

	function revealToday() {
		revealed = true;
		try {
			localStorage.setItem(seenKey(dailyDate), '1');
		} catch (_e) {}
	}

	async function retain(itemId: number) {
		if (retainedItems.some((i) => i.id === itemId)) return;
		if (retainedItems.length >= retainedCap) {
			showToast('your permanent shop is full', 'error');
			return;
		}
		try {
			const res = await fetch(`${API_URL}/shop/retained/${itemId}`, {
				method: 'POST',
				credentials: 'include'
			});
			if (res.ok) {
				showToast('moved to shop!', 'success');
				fetchRetained();
			} else {
				const data = await res.json().catch(() => ({}));
				showToast(data.error || 'could not save that item', 'error');
			}
		} catch (e) {
			console.error('Failed to retain item:', e);
		}
	}

	async function unretain(itemId: number) {
		try {
			const res = await fetch(`${API_URL}/shop/retained/${itemId}`, {
				method: 'DELETE',
				credentials: 'include'
			});
			if (res.ok) fetchRetained();
		} catch (e) {
			console.error('Failed to remove retained item:', e);
		}
	}

	function onDragStart(e: DragEvent, item: ShopItem) {
		draggingId = item.id;
		e.dataTransfer?.setData('text/plain', String(item.id));
		if (e.dataTransfer) e.dataTransfer.effectAllowed = 'move';
	}

	function onDragEnd() {
		draggingId = null;
		dropHover = false;
	}

	function onDropZoneDragOver(e: DragEvent) {
		e.preventDefault();
		dropHover = true;
	}

	function onDropZoneDragLeave() {
		dropHover = false;
	}

	async function onDropZoneDrop(e: DragEvent) {
		e.preventDefault();
		dropHover = false;
		const idStr = e.dataTransfer?.getData('text/plain');
		if (!idStr) return;
		await retain(Number(idStr));
		draggingId = null;
	}

	let dailyDropHover = $state(false);

	function onDailyZoneDragOver(e: DragEvent) {
		e.preventDefault();
		dailyDropHover = true;
	}

	function onDailyZoneDragLeave() {
		dailyDropHover = false;
	}

	async function onDailyZoneDrop(e: DragEvent) {
		e.preventDefault();
		dailyDropHover = false;
		const idStr = e.dataTransfer?.getData('text/plain');
		if (!idStr) return;
		const itemId = Number(idStr);
		if (retainedItems.some((i) => i.id === itemId)) {
			await unretain(itemId);
		}
		draggingId = null;
	}

	async function refreshPendingAddress() {
		try {
			const response = await fetch(`${API_URL}/shop/orders/pending-address`, {
				credentials: 'include'
			});
			if (response.ok) {
				const data = await response.json();
				pendingOrders = Array.isArray(data)
					? data.map((o: { id: number; itemName: string }) => ({
							orderId: o.id,
							itemName: o.itemName
						}))
					: [];
			}
		} catch (e) {
			console.error('Failed to check pending orders:', e);
		}
	}

	function handleTryLuck(orderId: number) {
		if (selectedItem) {
			winningItemName = selectedItem.name;
		}
		winningOrderId = orderId;
		selectedItem = null;
	}

	function handlePurchase(orderId: number) {
		if (selectedItem) {
			winningItemName = selectedItem.name;
		}
		winningOrderId = orderId;
		selectedItem = null;
	}

	function handleConsolation(orderId: number, rolled: number, needed: number) {
		consolationPromptId = orderId;
		consolationRolled = rolled;
		consolationNeeded = needed;
		selectedItem = null;
		fetchConsolationCredits();
	}

	function handleAddressComplete() {
		fetchShopItems(true);
		fetchDaily();
		fetchRetained();
		fetchGachapons();
		winningOrderId = null;
		winningItemName = null;
		refreshPendingAddress();
	}

	onDestroy(() => clearInterval(clock));

	onMount(async () => {
		clock = setInterval(() => {
			now = Date.now();
			if (dailyResetsAt !== null && now >= dailyResetsAt && !resetRefetched) {
				resetRefetched = true;
				setTimeout(() => {
					fetchDaily();
					fetchShopItems(true);
				}, 5000);
			}
		}, 1000);
		await getUser();
		fetchShopItems();
		fetchDaily();
		fetchRetained();
		fetchGachapons();
		fetchConsolationCredits();
		refreshPendingAddress();
	});
</script>

<svelte:head>
	<title>shop - scraps</title>
</svelte:head>

<div class="mx-auto max-w-6xl px-6 pt-24 pb-24 md:px-12">
	<h1 class="mb-2 text-4xl font-bold md:text-5xl">{$t.nav.shop}</h1>
	<p class="mb-8 text-lg text-gray-600">{$t.shop.itemsUpForGrabs}</p>

	{#if consolationCredits.length > 0 && consolationPromptId === null}
		<div
			class="mb-8 flex flex-wrap items-center justify-between gap-3 rounded-2xl border-4 border-yellow-500 bg-yellow-50 p-4"
		>
			<div>
				<p class="font-bold text-yellow-800">
					{consolationCredits.length === 1
						? $t.shop.oneConsolationWaiting
						: $t.shop.manyConsolationsWaiting.replace('{count}', String(consolationCredits.length))}
				</p>
				<p class="text-sm text-yellow-700">{$t.shop.consolationWaitingHint}</p>
			</div>
			<button
				onclick={() => claimConsolation(consolationCredits[0].id)}
				disabled={claimingConsolation}
				class="cursor-pointer rounded-full border-4 border-black bg-black px-5 py-2 font-bold text-white transition-all hover:bg-gray-800 disabled:opacity-50"
			>
				{claimingConsolation ? $t.shop.rollingConsolation : $t.shop.rollConsolation}
			</button>
		</div>
	{/if}

	<!-- New items of the day -->
	{#if dailyLoading}
		<div class="py-12 text-center">
			<p class="text-gray-600">{$t.shop.loadingItems}</p>
		</div>
	{:else}
		<div class="relative mb-12">
			<section class="rounded-2xl border border-gray-300 p-5 sm:p-6">
				<h2 class="mb-1 flex items-center gap-2 text-2xl font-bold">
					<Sparkles size={22} /> today's picks
				</h2>
				{#if resetIn}
					<p class="mb-1 text-sm font-bold">new picks in {resetIn} (resets at midnight ET)</p>
				{/if}
				<p class="mb-4 text-sm text-gray-600">
					Drag one down into <strong>your shop</strong> to keep it forever, even after today | or drag
					one back up here to let it go.
				</p>
				{#if visibleDailyItems.length === 0}
					<p
						ondragover={onDailyZoneDragOver}
						ondragleave={onDailyZoneDragLeave}
						ondrop={onDailyZoneDrop}
						role="list"
						class="mb-4 rounded-2xl border-4 border-dashed p-8 text-center transition-all {dailyDropHover
							? 'border-black bg-indigo-50 text-gray-600'
							: 'border-gray-300 text-gray-400'}"
					>
						you've already kept everything from today's picks
					</p>
				{/if}
				<div
					ondragover={onDailyZoneDragOver}
					ondragleave={onDailyZoneDragLeave}
					ondrop={onDailyZoneDrop}
					role="list"
					class="{visibleDailyItems.length > 5
						? 'flex snap-x overflow-x-auto'
						: 'grid grid-cols-5'} gap-2 rounded-2xl border-4 p-2 transition-all sm:gap-3 {dailyDropHover
						? 'border-dashed border-black bg-indigo-50'
						: 'border-transparent'}"
				>
					{#each visibleDailyItems as item (item.id)}
						<div
							role="listitem"
							draggable={true}
							ondragstart={(e) => onDragStart(e, item)}
							ondragend={onDragEnd}
							class="relative cursor-grab overflow-hidden rounded-xl border-4 border-black bg-white transition-all active:cursor-grabbing {visibleDailyItems.length >
							5
								? 'w-[calc(20%-0.4rem)] shrink-0 snap-start sm:w-[calc(20%-0.6rem)]'
								: ''} {draggingId === item.id ? 'opacity-30' : ''}"
						>
							<button
								onclick={() => (selectedItem = item)}
								class="w-full cursor-pointer p-2 text-left hover:opacity-90"
							>
								<div class="relative">
									<img
										loading="lazy"
										decoding="async"
										src={item.image}
										alt={item.name}
										class="mb-1 h-14 w-full object-contain sm:h-20"
									/>
									<span
										class="absolute top-0 right-0 rounded-full bg-black px-1.5 py-0.5 text-[10px] font-bold text-white"
									>
										{item.effectiveProbability.toFixed(0)}%
									</span>
								</div>
								<h3 class="truncate text-xs font-bold sm:text-sm">{item.name}</h3>
								<span class="flex items-center gap-1 text-xs font-bold sm:text-sm"
									><Spool size={12} />{getItemRollCost(item)}</span
								>
							</button>
							<div
								class="flex items-center justify-center gap-1 border-t-2 border-black py-1 text-[10px] font-bold text-gray-500"
								title="drag to keep forever"
							>
								<GripVertical size={12} />
							</div>
						</div>
					{/each}
				</div>
			</section>

			{#if !revealed}
				<button
					onclick={revealToday}
					out:fade={{ duration: 400 }}
					class="absolute inset-0 flex cursor-pointer flex-col items-center justify-center gap-3 rounded-2xl border-4 border-black bg-gradient-to-b from-indigo-50 to-white p-10 text-center transition-all hover:border-dashed"
				>
					<Sparkles size={36} />
					<h2 class="text-2xl font-bold">new items of the day</h2>
					<p class="text-gray-500">click to reveal today's 5 picks</p>
				</button>
			{/if}
		</div>
	{/if}

	<!-- Your permanent shop: drop target -->
	<h2 class="mb-1 flex items-center gap-2 text-2xl font-bold">
		<Bookmark size={22} /> your shop
	</h2>
	<p class="mb-4 text-sm text-gray-600">
		{retainedItems.length}/{retainedCap} slots used: items here stay yours forever, even after they rotate
		out.
	</p>
	<div
		ondragover={onDropZoneDragOver}
		ondragleave={onDropZoneDragLeave}
		ondrop={onDropZoneDrop}
		role="list"
		class="mb-12 min-h-40 rounded-2xl border-4 p-4 transition-all {dropHover
			? 'border-dashed border-black bg-indigo-50'
			: retainedItems.length > 0
				? 'border-solid border-black'
				: 'border-dashed border-gray-300'}"
	>
		{#if retainedLoading}
			<p class="py-8 text-center text-gray-500">loading…</p>
		{:else if retainedItems.length === 0}
			<p class="py-8 text-center text-gray-400">
				drag an item here from today's picks to keep it forever
			</p>
		{:else}
			<div class="grid grid-cols-1 gap-6 sm:grid-cols-2 md:grid-cols-3 lg:grid-cols-4">
				{#each retainedItems as item (item.id)}
					{@const rollCost = getItemRollCost(item)}
					<div
						role="listitem"
						draggable={true}
						ondragstart={(e) => onDragStart(e, item)}
						ondragend={onDragEnd}
						class="relative cursor-grab overflow-hidden rounded-2xl border-4 border-black transition-all active:cursor-grabbing {item.count ===
						0
							? 'opacity-50 grayscale'
							: ''} {draggingId === item.id ? 'opacity-30' : ''}"
					>
						<button
							onclick={() => (selectedItem = item)}
							class="w-full cursor-pointer p-4 text-left hover:opacity-90"
						>
							<div class="relative">
								<img
									loading="lazy"
									decoding="async"
									src={item.image}
									alt={item.name}
									class="mb-4 h-32 w-full object-contain"
								/>
								<span
									class="absolute top-0 right-0 rounded-full bg-black px-2 py-1 text-xs font-bold text-white"
								>
									{item.effectiveProbability.toFixed(0)}%
								</span>
							</div>
							<h3 class="mb-1 truncate text-xl font-bold">{item.name}</h3>
							<span class="flex items-center gap-1 text-lg font-bold"
								><Spool size={18} />{rollCost}</span
							>
							<span class="text-xs text-gray-500"
								>{item.count === 0
									? 'restocking'
									: isInfiniteStock(item.count)
										? '∞'
										: `${item.count} ${$t.shop.left}`}</span
							>
						</button>
						<button
							onclick={() => unretain(item.id)}
							class="flex w-full cursor-pointer items-center justify-center gap-1 border-t-2 border-black py-2 text-xs font-bold text-gray-500 hover:text-red-600"
						>
							<X size={14} /> remove from shop
						</button>
					</div>
				{/each}
			</div>
		{/if}
	</div>

	<h2 class="mt-12 mb-1 flex items-center gap-2 text-2xl font-bold">
		<PackageOpen size={22} /> gachapons
	</h2>
	<p class="mb-4 text-sm text-gray-600">
		you're guaranteed to get one item from a gachapon! it might be a bit pricier, but you won't lose
		any chances here.
	</p>
	{#if gachaponsLoading}
		<div class="py-8 text-center text-gray-500">loading…</div>
	{:else if gachapons.length === 0}
		<p class="rounded-2xl border-4 border-dashed border-gray-300 p-8 text-center text-gray-400">
			no gachapons right now
		</p>
	{:else}
		<div class="grid grid-cols-1 gap-6 sm:grid-cols-2 lg:grid-cols-3">
			{#each gachapons as gachapon (gachapon.id)}
				{@const inStock = gachapon.items.filter((i) => i.count !== 0)}
				<div class="overflow-hidden rounded-2xl border-4 border-black bg-white">
					<button
						onclick={() => (detailGachapon = gachapon)}
						class="w-full cursor-pointer p-4 text-left hover:opacity-90"
					>
						<div class="mb-4 flex h-48 w-full items-center justify-center rounded-xl bg-gray-50">
							{#if gachapon.image}
								<img
									loading="lazy"
									decoding="async"
									src={gachapon.image}
									alt={gachapon.name}
									class="h-full w-full object-contain"
								/>
							{:else}
								<HelpCircle size={64} strokeWidth={2.5} class="text-gray-400" />
							{/if}
						</div>
						<h3 class="mb-1 truncate text-xl font-bold">{gachapon.name}</h3>
						<span class="flex items-center gap-1 text-lg font-bold"
							><Spool size={18} />{gachapon.price}</span
						>
						<span class="text-xs text-gray-500">
							{inStock.length === 0 ? 'sold out' : `${gachapon.items.length} possible items`}
						</span>
					</button>
				</div>
			{/each}
		</div>
	{/if}
</div>

{#if selectedItem}
	<ShopItemModal
		item={selectedItem}
		onClose={() => (selectedItem = null)}
		onTryLuck={handleTryLuck}
		onConsolation={handleConsolation}
		onPurchase={handlePurchase}
	/>
{/if}

{#if detailGachapon && !pullReveal}
	<GachaponDetailModal
		gachapon={detailGachapon}
		pulling={pullingGachaponId === detailGachapon.id}
		onPull={() => detailGachapon && pullGachapon(detailGachapon)}
		onClose={() => (detailGachapon = null)}
	/>
{/if}

{#if pullReveal}
	<GachaponPull
		itemName={pullReveal.itemName}
		itemImage={pullReveal.itemImage}
		gachaponName={pullReveal.gachaponName}
		onDone={finishPullReveal}
	/>
{/if}

{#if winningOrderId && winningItemName && !pullReveal && !consolationReveal}
	<AddressSelectModal
		orderId={winningOrderId}
		itemName={winningItemName}
		onClose={() => {
			winningOrderId = null;
			winningItemName = null;
			refreshPendingAddress();
		}}
		onComplete={handleAddressComplete}
	/>
{/if}

{#if consolationPromptId}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && dismissConsolationPrompt()}
		onkeydown={(e) => e.key === 'Escape' && dismissConsolationPrompt()}
		role="dialog"
		tabindex="-1"
	>
		<div class="w-full max-w-md rounded-2xl border-4 border-black bg-white p-6 text-center">
			<div class="mb-4 rounded-xl border-2 border-yellow-400 bg-yellow-50 p-4">
				<p class="font-bold text-yellow-800">{$t.shop.betterLuckNextTime}</p>
				<p class="mt-1 text-sm text-yellow-700">
					{$t.shop.youRolledButNeeded
						.replace('{rolled}', String(consolationRolled))
						.replace('{needed}', String(consolationNeeded))}
				</p>
				<p class="mt-2 text-sm text-yellow-700">{$t.shop.consolationMessage}</p>
			</div>
			<div class="flex flex-col gap-2">
				<button
					onclick={() => consolationPromptId && claimConsolation(consolationPromptId)}
					disabled={claimingConsolation}
					class="cursor-pointer rounded-full border-4 border-black bg-black px-6 py-3 font-bold text-white transition-all hover:bg-gray-800 disabled:opacity-50"
				>
					{claimingConsolation ? $t.shop.rollingConsolation : $t.shop.rollConsolation}
				</button>
				<button
					onclick={dismissConsolationPrompt}
					disabled={claimingConsolation}
					class="cursor-pointer rounded-full border-4 border-black px-6 py-2 font-bold transition-all hover:border-dashed disabled:opacity-50"
				>
					{$t.shop.rollConsolationLater}
				</button>
			</div>
		</div>
	</div>
{/if}

{#if consolationReveal}
	<GachaponPull
		itemName={consolationReveal.itemName}
		itemImage={consolationReveal.itemImage}
		gachaponName={$t.shop.consolationRollTitle}
		onDone={finishConsolationReveal}
	/>
{/if}

<SuggestItemButton />

<a
	href="/orders"
	class="fixed right-4 bottom-6 z-40 flex cursor-pointer items-center gap-2 rounded-full border-4 border-black bg-black px-4 py-2 font-bold text-white transition-all duration-200 hover:bg-gray-800 sm:right-6 sm:px-6 sm:py-3"
>
	<PackageCheck size={20} />
	<span class="hidden sm:inline">{$t.shop.myOrders}</span>
	{#if pendingOrders.length > 0}
		<span
			class="absolute -top-2 -right-2 flex h-6 min-w-6 items-center justify-center rounded-full border-2 border-black bg-white px-1 text-xs font-bold text-black"
			title="{pendingOrders.length} order{pendingOrders.length === 1
				? ''
				: 's'} still need a shipping address"
		>
			{pendingOrders.length}
		</span>
	{/if}
</a>
