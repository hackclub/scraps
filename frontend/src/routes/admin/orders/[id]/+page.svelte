<script lang="ts">
	import { onMount } from 'svelte';
	import { goto } from '$app/navigation';
	import { page } from '$app/stores';
	import {
		Check,
		X,
		Trash2,
		ArrowLeft,
		ShieldAlert,
		ListChecks,
		Mail,
		Undo2,
		Clock
	} from '@lucide/svelte';
	import { getUser, requireLogin } from '$lib/auth-client';
	import { API_URL } from '$lib/config';
	import CopyableFields from '$lib/components/admin/CopyableFields.svelte';
	import CopyLine from '$lib/components/admin/CopyLine.svelte';
	import { showToast } from '$lib/stores';
	import { t } from '$lib/i18n';
	import { safeUrl } from '$lib/safeUrl';
	import FulfillFewModal from '$lib/components/admin/FulfillFewModal.svelte';
	import QuantityBadge from '$lib/components/admin/QuantityBadge.svelte';
	import OrderStatusBadge from '$lib/components/admin/OrderStatusBadge.svelte';
	import LetterButton from '$lib/components/admin/LetterButton.svelte';
	import {
		type ShippingAddress,
		parseShippingAddress,
		addressKey,
		formatAddressLine,
		formatPasteLine,
		orderVerb,
		findAddressConflicts
	} from '$lib/address';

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
		laterReason: string | null;
		currentAddress: ShippingAddress | null;
		userId: number;
		username: string;
		slackId: string | null;
		hackatimeBanned: boolean;
		otherOrders: OtherOrder[];
	}

	interface OtherOrder {
		id: number;
		quantity: number;
		totalPrice: number;
		status: string;
		orderType: string;
		size: string | null;
		isFulfilled: boolean;
		trackingNumber: string | null;
		shippingAddress: string | null;
		createdAt: string;
		itemName: string;
		itemImage: string;
		laterReason: string | null;
	}

	function keyOf(raw: string | null): string {
		return addressKey(parseShippingAddress(raw));
	}

	function formatName(addr: ShippingAddress): string {
		return `${addr.firstName} ${addr.lastName}`.trim();
	}

	interface User {
		id: number;
		role: string;
	}

	let orderId = $derived($page.params.id);
	let user = $state<User | null>(null);
	let order = $state<Order | null>(null);
	let loading = $state(true);
	let notFound = $state(false);
	let ordersListUrl = $state('/admin/orders');
	let actionLoading = $state(false);
	let trackingInput = $state('');
	let notesInput = $state('');
	let notesLoading = $state(false);
	let userNoteInput = $state('');
	let userNoteLoading = $state(false);
	let confirmDelete = $state(false);
	let confirmReason = $state('');
	let showLater = $state(false);
	let laterInput = $state('');
	let laterLoading = $state(false);
	let confirmUndo = $state(false);
	let undoMessage = $state('');
	let undoPreview = $state<{
		rollRefund: number;
		upgradeRefund: number;
		totalRefund: number;
		restock: number;
	} | null>(null);
	let undoPreviewError = $state<string | null>(null);

	let isInactive = $derived(!!order && ['cancelled', 'deleted'].includes(order.status));
	let canUndo = $derived(
		!!order && ['purchase', 'luck_win'].includes(order.orderType) && !isInactive
	);
	let authorized = $state(false);
	let bulkLoading = $state(false);
	let fulfillingId = $state<number | null>(null);
	let showFulfillFew = $state(false);

	function isOpen(o: { isFulfilled: boolean; status: string }) {
		return !o.isFulfilled && !['cancelled', 'deleted'].includes(o.status);
	}

	function isReady(o: { isFulfilled: boolean; status: string; laterReason: string | null }) {
		return isOpen(o) && !o.laterReason;
	}

	let openOthers = $derived(order ? order.otherOrders.filter(isOpen) : []);
	let openCount = $derived(openOthers.length + (order && isOpen(order) ? 1 : 0));
	let sameAddressOthers = $derived(
		order
			? openOthers.filter(
					(o) => isReady(o) && keyOf(o.shippingAddress) === keyOf(order!.shippingAddress)
				)
			: []
	);
	let differentAddressOthers = $derived(
		order
			? openOthers.filter((o) => keyOf(o.shippingAddress) !== keyOf(order!.shippingAddress))
			: []
	);
	let bulkCount = $derived(sameAddressOthers.length + (order && isReady(order) ? 1 : 0));
	let bulkItems = $derived(
		sameAddressOthers.reduce((sum, o) => sum + o.quantity, 0) +
			(order && isReady(order) ? order.quantity : 0)
	);
	let fulfillOptions = $derived(
		order
			? [
					...(isOpen(order) ? [{ ...order, differentAddress: false }] : []),
					...openOthers.map((o) => ({
						...o,
						differentAddress: keyOf(o.shippingAddress) !== keyOf(order!.shippingAddress)
					}))
				]
			: []
	);
	let letterAddress = $derived(
		order ? (order.currentAddress ?? parseShippingAddress(order.shippingAddress)) : null
	);
	let letterAddressDiffers = $derived(
		!!order?.currentAddress &&
			!!order.shippingAddress &&
			addressKey(order.currentAddress) !== keyOf(order.shippingAddress)
	);
	let conflictingAddressOrders = $derived(
		order ? findAddressConflicts(parseShippingAddress(order.shippingAddress), openOthers) : []
	);

	onMount(async () => {
		try {
			ordersListUrl = localStorage.getItem('admin-orders-url') ?? '/admin/orders';
		} catch {}
		user = await getUser();
		if (!user) {
			requireLogin();
			return;
		}
		if (user.role !== 'admin' && user.role !== 'creator') {
			goto('/dashboard');
			return;
		}
		authorized = true;
	});

	$effect(() => {
		if (authorized && orderId) fetchOrder(orderId);
	});

	async function fulfillOther(other: OtherOrder) {
		const response = await fetch(`${API_URL}/admin/orders/${other.id}`, {
			method: 'PATCH',
			headers: { 'Content-Type': 'application/json' },
			credentials: 'include',
			body: JSON.stringify({ isFulfilled: true, trackingNumber: trackingInput.trim() || null })
		});
		if (!response.ok) {
			const data = await response.json().catch(() => ({}));
			throw new Error(data.error || `failed to fulfill order #${other.id}`);
		}
		other.isFulfilled = true;
		other.trackingNumber = trackingInput.trim() || null;
	}

	async function fulfillOne(other: OtherOrder) {
		fulfillingId = other.id;
		try {
			await fulfillOther(other);
			showToast(`order #${other.id} marked as fulfilled`, 'success');
		} catch (e) {
			showToast((e as Error).message, 'error');
		} finally {
			fulfillingId = null;
		}
	}

	function noteToSend(): string | undefined {
		if (!order) return undefined;
		const note = userNoteInput.trim();
		if (isReady(order)) return note;
		return note && note !== (order.userNote ?? '').trim() ? note : undefined;
	}

	function fulfillAll() {
		if (!order) return;
		fulfillBatch(
			[...(isReady(order) ? [order.id] : []), ...sameAddressOthers.map((o) => o.id)],
			noteToSend()
		);
	}

	async function fulfillBatch(batch: number[], message?: string) {
		if (!order || batch.length === 0 || bulkLoading) return;
		bulkLoading = true;
		const tracking = trackingInput.trim() || null;
		try {
			const response = await fetch(`${API_URL}/admin/orders/fulfill`, {
				method: 'POST',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({
					orderIds: batch,
					trackingNumber: tracking,
					mainOrderId: order.id,
					userNote: message
				})
			});
			const data = await response.json().catch(() => ({}));
			if (!response.ok || data.error) throw new Error(data.error || 'failed to fulfill orders');
			if (batch.includes(order.id)) {
				order.isFulfilled = true;
				order.fulfilledAt = new Date().toISOString();
				order.fulfilledByUsername = data.fulfilledByUsername ?? null;
				if (tracking) order.trackingNumber = tracking;
				if (message !== undefined) {
					order.userNote = message;
					userNoteInput = message;
				}
			}
			for (const other of order.otherOrders) {
				if (batch.includes(other.id)) {
					other.isFulfilled = true;
					if (tracking) other.trackingNumber = tracking;
				}
			}
			showFulfillFew = false;
			showToast(
				`fulfilled ${batch.length} order${batch.length === 1 ? '' : 's'}${data.dmSent ? ', sent 1 DM' : ', DM not sent'}`,
				data.dmSent ? 'success' : 'error'
			);
		} catch (e) {
			showToast((e as Error).message, 'error');
		} finally {
			bulkLoading = false;
		}
	}

	async function fetchOrder(id: string) {
		loading = true;
		notFound = false;
		try {
			const response = await fetch(`${API_URL}/admin/orders/${id}`, {
				credentials: 'include'
			});
			if (response.ok) {
				order = await response.json();
				notesInput = order?.internalNotes ?? '';
				userNoteInput = order?.userNote ?? '';
				trackingInput = order?.trackingNumber ?? '';
			} else if (response.status === 404) {
				notFound = true;
			}
		} catch (_e) {
			showToast('failed to load order', 'error');
		} finally {
			loading = false;
		}
	}

	async function toggleFulfilled() {
		if (!order) return;
		actionLoading = true;
		try {
			const patchBody: Record<string, unknown> = { isFulfilled: !order.isFulfilled };
			if (!order.isFulfilled) {
				patchBody.trackingNumber = trackingInput.trim() || null;
				patchBody.userNote = userNoteInput.trim();
			}
			const response = await fetch(`${API_URL}/admin/orders/${order.id}`, {
				method: 'PATCH',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify(patchBody)
			});
			if (response.ok) {
				const wasFulfilled = order.isFulfilled;
				const data = await response.json().catch(() => ({}));
				order.isFulfilled = !wasFulfilled;
				order.fulfilledAt = data.fulfilledAt ?? null;
				order.fulfilledByUsername = data.fulfilledByUsername ?? null;
				if (!wasFulfilled) {
					order.trackingNumber = trackingInput.trim() || null;
					order.userNote = data.userNote ?? '';
				}
				showToast(
					wasFulfilled ? 'order marked as unfulfilled' : 'order marked as fulfilled',
					'success'
				);
			} else {
				const data = await response.json().catch(() => ({}));
				showToast(data.error || 'failed to update order', 'error');
			}
		} catch (_e) {
			showToast('failed to update order', 'error');
		} finally {
			actionLoading = false;
		}
	}

	function openLater() {
		laterInput = order?.laterReason ?? '';
		showLater = true;
	}

	async function saveLater(reason: string) {
		if (!order || laterLoading) return;
		laterLoading = true;
		try {
			const response = await fetch(`${API_URL}/admin/orders/${order.id}/later`, {
				method: 'PATCH',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({ reason })
			});
			const data = await response.json().catch(() => ({}));
			if (response.ok) {
				order.laterReason = data.laterReason ?? null;
				showLater = false;
				showToast(
					order.laterReason ? 'moved to fulfill later' : 'moved back to pending',
					'success'
				);
			} else {
				showToast(data.error || 'failed to update order', 'error');
			}
		} catch (_e) {
			showToast('failed to update order', 'error');
		} finally {
			laterLoading = false;
		}
	}

	async function saveOrderNotes() {
		if (!order) return;
		notesLoading = true;
		try {
			const response = await fetch(`${API_URL}/admin/orders/${order.id}/notes`, {
				method: 'PATCH',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({ internalNotes: notesInput })
			});
			const data = await response.json().catch(() => ({}));
			if (response.ok) {
				order.internalNotes = notesInput;
				showToast('note saved', 'success');
			} else {
				showToast(data.error || 'failed to save note', 'error');
			}
		} catch (_e) {
			showToast('failed to save note', 'error');
		} finally {
			notesLoading = false;
		}
	}

	async function saveUserNote() {
		if (!order) return;
		userNoteLoading = true;
		try {
			const response = await fetch(`${API_URL}/admin/orders/${order.id}`, {
				method: 'PATCH',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({ userNote: userNoteInput })
			});
			const data = await response.json().catch(() => ({}));
			if (response.ok) {
				order.userNote = userNoteInput;
				showToast('note saved: will be sent via Slack DM when the order is fulfilled', 'success');
			} else {
				showToast(data.error || 'failed to save note', 'error');
			}
		} catch (_e) {
			showToast('failed to save note', 'error');
		} finally {
			userNoteLoading = false;
		}
	}

	async function openUndo() {
		if (!order) return;
		confirmUndo = true;
		undoPreview = null;
		undoPreviewError = null;
		try {
			const response = await fetch(`${API_URL}/admin/orders/${order.id}/undo-preview`, {
				credentials: 'include'
			});
			const json = await response.json().catch(() => null);
			if (response.ok) undoPreview = json;
			else undoPreviewError = json?.error || 'failed to load refund';
		} catch (_e) {
			undoPreviewError = 'failed to load refund';
		}
	}

	function closeUndo() {
		confirmUndo = false;
		undoMessage = '';
	}

	async function undoOrder() {
		if (!order) return;
		actionLoading = true;
		try {
			const response = await fetch(`${API_URL}/admin/orders/${order.id}/undo`, {
				method: 'POST',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({ message: undoMessage.trim() || undefined })
			});
			const json = await response.json().catch(() => null);
			if (response.ok) {
				showToast(
					`refunded ${json.totalRefund} scraps${json.dmSent ? ', user notified on slack' : ''}`,
					'success'
				);
				closeUndo();
				await fetchOrder(String(order.id));
			} else {
				showToast(json?.error || 'failed to undo', 'error');
			}
		} catch (_e) {
			showToast('failed to undo order', 'error');
		} finally {
			actionLoading = false;
		}
	}

	async function deleteOrder() {
		if (!order) return;
		actionLoading = true;
		try {
			const response = await fetch(`${API_URL}/admin/orders/${order.id}`, {
				method: 'DELETE',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({ reason: confirmReason })
			});
			const text = await response.text();
			let json: Record<string, string> | null = null;
			try {
				json = JSON.parse(text);
			} catch {
				// ignore parse error
			}
			if (response.ok) {
				showToast('order deleted', 'success');
				goto(ordersListUrl);
			} else {
				const err = (json && (json.error || json.message)) || text || 'failed to delete';
				showToast(err, 'error');
			}
		} catch (_e) {
			showToast('failed to delete order', 'error');
		} finally {
			actionLoading = false;
			confirmDelete = false;
			confirmReason = '';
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
</script>

<svelte:head>
	<title>order #{orderId} - {$t.nav.admin} - scraps</title>
</svelte:head>

<div class="mx-auto max-w-6xl px-6 pt-24 pb-24 md:px-12">
	<a
		href={ordersListUrl}
		class="mb-6 inline-flex items-center gap-2 font-bold text-gray-500 hover:underline"
	>
		<ArrowLeft size={18} />
		back to orders
	</a>

	{#if loading}
		<div class="py-12 text-center text-gray-500">{$t.common.loading}</div>
	{:else if notFound || !order}
		<div class="py-12 text-center text-gray-500">order not found</div>
	{:else}
		<div class="grid items-start gap-6 lg:grid-cols-[minmax(0,1fr)_20rem]">
			<div
				class="overflow-hidden rounded-3xl border-4 {order.hackatimeBanned
					? 'border-red-500 bg-red-50'
					: 'border-black bg-white'} shadow-[8px_8px_0px_0px_rgba(0,0,0,1)]"
			>
				<div class="flex flex-wrap items-center gap-4 p-6">
					<img
						src={order.itemImage}
						alt={order.itemName}
						class="h-16 w-16 shrink-0 rounded-lg border-2 border-black object-cover"
					/>
					<div class="min-w-0 flex-1">
						<div class="flex flex-wrap items-center gap-2">
							<h1 class="text-2xl font-bold md:text-3xl">{order.itemName}</h1>
							<QuantityBadge quantity={order.quantity} />
						</div>
						<div class="flex flex-wrap items-center gap-2 text-sm text-gray-600">
							<a href="/admin/users/{order.userId}" class="font-bold hover:underline"
								>@{order.username}</a
							>
							<span class="text-gray-400">•</span>
							<span>{formatDate(order.createdAt)}</span>
							<span class="text-gray-400">•</span>
							<span class="font-bold">{order.totalPrice} scraps</span>
							{#if order.size}
								<span class="text-gray-400">•</span>
								<span
									class="rounded-full border-2 border-black px-2 py-0.5 text-xs font-bold text-black"
									>size {order.size}</span
								>
							{/if}
						</div>
					</div>
					<div class="flex shrink-0 flex-wrap items-center gap-2">
						<OrderStatusBadge status={order.status} isFulfilled={order.isFulfilled} />
						{#if order.isFulfilled}
							<span
								class="inline-flex items-center gap-1 rounded-full border-2 border-green-600 bg-green-100 px-2 py-0.5 text-xs font-bold text-green-700"
							>
								<Check size={12} />
								fulfilled{order.fulfilledByUsername
									? ` by @${order.fulfilledByUsername}`
									: ''}{order.fulfilledAt ? ` on ${formatDate(order.fulfilledAt)}` : ''}
							</span>
						{/if}
						{#if order.hackatimeBanned}
							<span
								class="inline-flex items-center gap-1 rounded-full border-2 border-red-600 bg-red-100 px-2 py-0.5 text-xs font-bold text-red-700"
							>
								<ShieldAlert size={12} />
								ht banned
							</span>
						{/if}
					</div>
				</div>

				<div class="border-t-4 border-dashed border-gray-200 p-6">
					{#if order.hackatimeBanned}
						<p
							class="mb-4 rounded-xl border-2 border-red-500 bg-red-100 p-3 text-sm font-bold text-red-700"
						>
							this user is hackatime banned: do not fulfill
						</p>
					{/if}

					{#if order.laterReason && isOpen(order)}
						<div class="mb-4 rounded-xl border-2 border-blue-600 bg-blue-50 p-3 text-blue-800">
							<p class="text-xs font-bold uppercase">fulfill later</p>
							<p class="font-bold break-words whitespace-pre-wrap">{order.laterReason}</p>
							<div class="mt-2 flex flex-wrap gap-2 text-xs font-bold">
								<button
									onclick={openLater}
									disabled={laterLoading}
									class="cursor-pointer rounded-full border-2 border-blue-600 px-3 py-1 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
								>
									edit reason
								</button>
								<button
									onclick={() => saveLater('')}
									disabled={laterLoading}
									class="cursor-pointer rounded-full border-2 border-blue-600 px-3 py-1 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
								>
									move back to pending
								</button>
							</div>
						</div>
					{/if}

					<div class="flex flex-col gap-6 md:flex-row md:items-start md:justify-between">
						<div class="min-w-0 flex-1 text-sm">
							{#if order.notes}
								<p class="mb-3 text-gray-600"><strong>Notes:</strong> {order.notes}</p>
							{/if}

							{#if parseShippingAddress(order.shippingAddress)}
								{@const addr = parseShippingAddress(order.shippingAddress)!}
								{#if conflictingAddressOrders.length > 0}
									<div
										class="mb-3 rounded-xl border-2 border-yellow-600 bg-yellow-50 p-3 text-xs text-yellow-800"
									>
										<p class="mb-1 font-bold">
											are you sure this is the right address? @{order.username} has {conflictingAddressOrders.length}
											other order{conflictingAddressOrders.length === 1 ? '' : 's'} with a different address:
										</p>
										<ul class="flex flex-col gap-0.5">
											{#each conflictingAddressOrders as c (c.id)}
												<li>
													<a href="/admin/orders/{c.id}" class="font-bold hover:underline"
														>#{c.id}</a
													>
													{c.itemName} · {orderVerb(c.orderType, $t.address)}
													{formatDate(c.createdAt)}: {c.address}
												</li>
											{/each}
										</ul>
									</div>
								{/if}
								<div class="rounded-xl border-2 border-gray-300 bg-white p-4">
									<p class="mb-2 text-xs font-bold text-gray-500 uppercase">
										shipping address <span class="text-gray-400 normal-case"
											>(double-click to copy)</span
										>
									</p>
									<CopyableFields
										fields={[
											['name', formatName(addr)],
											['address 1', addr.address1],
											['address 2', addr.address2],
											['city', addr.city],
											['state', addr.state],
											['zip', addr.postalCode],
											['country', addr.country],
											['phone', order.phone || addr.phone],
											['email', order.email]
										]}
									/>
									<CopyLine
										value={formatPasteLine(addr, {
											phone: order.phone || addr.phone,
											email: order.email
										})}
									/>
								</div>
							{:else if order.orderType === 'win'}
								<div class="rounded-xl border-2 border-yellow-300 bg-yellow-100 p-4">
									<p class="font-bold text-yellow-700">no shipping address provided</p>
								</div>
							{/if}
							{#if (order.phone || order.email) && !parseShippingAddress(order.shippingAddress)}
								<div class="mt-2 rounded-xl border-2 border-gray-300 bg-white p-4">
									<CopyableFields
										fields={[
											['phone', order.phone],
											['email', order.email]
										]}
									/>
								</div>
							{/if}

							<div class="mt-2 rounded-xl border-2 border-gray-300 bg-white p-4">
								<p class="mb-2 text-xs font-bold text-gray-500 uppercase">
									internal notes (admins only)
								</p>
								<textarea
									bind:value={notesInput}
									placeholder="anything weird about this order? leave a note for other admins"
									rows="2"
									class="w-full rounded-lg border-2 border-black px-3 py-2 text-sm transition-all duration-200 placeholder:text-gray-400 focus:border-dashed focus:outline-none"
								></textarea>
								<button
									onclick={saveOrderNotes}
									disabled={notesLoading}
									class="mt-2 cursor-pointer rounded-full border-2 border-black px-3 py-1 text-xs font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
								>
									{notesLoading ? 'saving...' : 'save note'}
								</button>
							</div>

							<div class="mt-2 rounded-xl border-2 border-gray-300 bg-white p-4">
								<p class="mb-2 text-xs font-bold text-gray-500 uppercase">
									note to user (saved and sent via slack dm when you fulfill)
								</p>
								{#if order.slackId}
									<textarea
										bind:value={userNoteInput}
										placeholder="e.g. sorry for the wait! sizing ran small so we bumped you up a size"
										rows="2"
										class="w-full rounded-lg border-2 border-black px-3 py-2 text-sm transition-all duration-200 placeholder:text-gray-400 focus:border-dashed focus:outline-none"
									></textarea>
									<button
										onclick={saveUserNote}
										disabled={userNoteLoading}
										class="mt-2 flex cursor-pointer items-center gap-1 rounded-full border-2 border-black px-3 py-1 text-xs font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
									>
										<Mail size={12} />
										{userNoteLoading ? 'saving...' : 'save note'}
									</button>
								{:else}
									<p class="text-xs text-gray-400">no slack account linked for this user</p>
								{/if}
							</div>
						</div>

						<!-- Actions -->
						<div class="flex shrink-0 flex-col gap-3 md:w-48">
							{#if !order.isFulfilled && !isInactive}
								<input
									type="text"
									inputmode="url"
									placeholder="tracking link (optional)"
									bind:value={trackingInput}
									class="w-full rounded-lg border-2 border-black px-3 py-2 text-sm font-bold transition-all duration-200 placeholder:text-gray-400 focus:border-dashed focus:outline-none"
								/>
							{:else if order.trackingNumber}
								<div class="rounded-lg border-2 border-gray-300 bg-gray-50 px-3 py-2 text-sm">
									<p class="text-xs font-bold text-gray-500 uppercase">tracking</p>
									<p class="font-bold break-all">
										{#if order.trackingNumber.startsWith('ltr!')}
											<a
												href="https://mail.hackclub.com/back_office/letters/{order.trackingNumber}"
												target="_blank"
												rel="noopener noreferrer"
												class="text-blue-600 hover:underline"
											>
												{order.trackingNumber}
											</a>
										{:else if safeUrl(order.trackingNumber)}
											<a
												href={safeUrl(order.trackingNumber)}
												target="_blank"
												rel="noopener noreferrer"
												class="text-blue-600 hover:underline"
											>
												{order.trackingNumber}
											</a>
										{:else}
											{order.trackingNumber}
										{/if}
									</p>
								</div>
							{/if}
							{#if !isInactive || order.isFulfilled}
								<button
									onclick={toggleFulfilled}
									disabled={actionLoading}
									class="flex w-full cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 disabled:cursor-not-allowed disabled:opacity-50 {order.isFulfilled
										? 'bg-gray-200 hover:border-dashed hover:bg-gray-300'
										: 'bg-green-500 text-white hover:border-dashed hover:bg-green-600'}"
								>
									{#if order.isFulfilled}
										<X size={16} />
										{$t.admin.unfulfill}
									{:else}
										<Check size={16} />
										{$t.admin.fulfill}
									{/if}
								</button>
							{/if}
							{#if isReady(order)}
								<button
									onclick={openLater}
									disabled={actionLoading || bulkLoading}
									class="flex w-full cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
								>
									<Clock size={16} />
									fulfill later
								</button>
							{/if}
							{#if fulfillOptions.length > 1}
								<button
									onclick={() => (showFulfillFew = true)}
									disabled={bulkLoading || actionLoading}
									class="flex w-full cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
								>
									<ListChecks size={16} />
									fulfill few
								</button>
							{/if}
							<LetterButton
								address={letterAddress}
								name={order.username}
								class="w-full border-4 px-3 py-2"
							/>
							{#if letterAddressDiffers && letterAddress}
								<p class="text-xs text-yellow-700">
									letter uses their current account address, not this order's: {formatAddressLine(
										letterAddress
									)}
								</p>
							{/if}
							{#if canUndo}
								<button
									onclick={openUndo}
									class="flex w-full cursor-pointer items-center justify-center gap-1 rounded-full border-4 border-black px-3 py-2 font-bold transition-all duration-200 hover:border-dashed"
								>
									<Undo2 size={16} />
									undo purchase
								</button>
							{/if}
							<button
								onclick={() => (confirmDelete = true)}
								class="flex w-full cursor-pointer items-center justify-center gap-1 rounded-full border-4 border-red-600 px-3 py-2 font-bold text-red-600 transition-all duration-200 hover:border-dashed"
								title="delete order"
							>
								<Trash2 size={16} />
								delete order
							</button>
						</div>
					</div>
				</div>
			</div>

			<aside
				class="rounded-3xl border-4 border-black bg-white p-4 shadow-[8px_8px_0px_0px_rgba(0,0,0,1)] lg:sticky lg:top-24"
			>
				<h2 class="mb-1 text-lg font-bold">other orders from @{order.username}</h2>
				<p class="mb-3 text-xs break-words text-gray-500">
					{openCount} unfulfilled in total, including this one{trackingInput.trim()
						? `. fulfilling uses tracking link ${trackingInput.trim()}`
						: ''}
				</p>
				{#if differentAddressOthers.length > 0}
					<div
						class="mb-3 rounded-xl border-2 border-yellow-600 bg-yellow-50 p-2 text-xs text-yellow-800"
					>
						<p class="mb-1 font-bold">
							{differentAddressOthers.length} ship{differentAddressOthers.length === 1 ? 's' : ''} to
							a different address, not included in fulfill all:
						</p>
						<ul class="flex flex-col gap-0.5">
							{#each differentAddressOthers as d (d.id)}
								<li>
									<a href="/admin/orders/{d.id}" class="font-bold hover:underline">#{d.id}</a>
									{d.itemName}{d.size ? ` (${d.size})` : ''}{d.quantity > 1
										? ` ×${d.quantity}`
										: ''}
								</li>
							{/each}
						</ul>
					</div>
				{/if}
				{#if bulkCount > 1}
					<button
						onclick={fulfillAll}
						disabled={bulkLoading || actionLoading}
						class="mb-4 flex w-full cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black bg-green-500 px-4 py-2 font-bold text-white transition-all duration-200 hover:border-dashed hover:bg-green-600 disabled:cursor-not-allowed disabled:opacity-50"
					>
						<Check size={16} />
						{bulkLoading
							? 'fulfilling...'
							: `fulfill all ${bulkCount} (${bulkItems > bulkCount ? `${bulkItems} items, ` : ''}1 DM)`}
					</button>
				{/if}
				{#if order.otherOrders.length === 0}
					<p class="text-sm text-gray-400">no other orders</p>
				{:else}
					<ul class="flex flex-col gap-2">
						{#each order.otherOrders as other (other.id)}
							<li
								class="rounded-xl border-2 p-2 {isOpen(other)
									? 'border-black'
									: 'border-gray-200 opacity-60'}"
							>
								<div class="flex items-center gap-2">
									<img
										loading="lazy"
										decoding="async"
										src={other.itemImage}
										alt={other.itemName}
										class="h-10 w-10 shrink-0 rounded-lg border-2 border-black object-cover"
									/>
									<a href="/admin/orders/{other.id}" class="min-w-0 flex-1 hover:underline">
										<p class="truncate text-sm font-bold">{other.itemName}</p>
										<p class="text-xs text-gray-500">
											#{other.id}{other.size ? ` • size ${other.size}` : ''}
										</p>
									</a>
									<QuantityBadge quantity={other.quantity} />
								</div>
								<div class="mt-2 flex flex-wrap items-center gap-1">
									<OrderStatusBadge status={other.status} isFulfilled={other.isFulfilled} />
									{#if other.isFulfilled}
										<span
											class="inline-flex items-center gap-1 rounded-full border-2 border-green-600 bg-green-100 px-2 py-0.5 text-xs font-bold text-green-700"
										>
											<Check size={12} />
											fulfilled
										</span>
									{/if}
									{#if other.laterReason && isOpen(other)}
										<span
											class="rounded-xl border-2 border-blue-600 bg-blue-100 px-2 py-0.5 text-xs font-bold break-words text-blue-700"
										>
											later: {other.laterReason}
										</span>
									{/if}
									{#if isOpen(other) && keyOf(other.shippingAddress) !== keyOf(order.shippingAddress)}
										<span
											class="rounded-full border-2 border-yellow-600 bg-yellow-100 px-2 py-0.5 text-xs font-bold text-yellow-700"
										>
											different address
										</span>
									{/if}
									{#if isOpen(other)}
										<button
											onclick={() => fulfillOne(other)}
											disabled={bulkLoading || fulfillingId === other.id}
											class="ml-auto cursor-pointer rounded-full border-2 border-black px-2 py-0.5 text-xs font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
										>
											{fulfillingId === other.id ? '...' : $t.admin.fulfill}
										</button>
									{/if}
								</div>
							</li>
						{/each}
					</ul>
				{/if}
			</aside>
		</div>
	{/if}
</div>

{#if showFulfillFew && order}
	<FulfillFewModal
		options={fulfillOptions}
		username={order.username}
		hasSlack={!!order.slackId}
		savedMessage={noteToSend() ?? ''}
		loading={bulkLoading}
		bind:tracking={trackingInput}
		onconfirm={fulfillBatch}
		onclose={() => (showFulfillFew = false)}
	/>
{/if}

{#if showLater && order}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && (showLater = false)}
		onkeydown={(e) => e.key === 'Escape' && (showLater = false)}
		role="dialog"
		aria-modal="true"
		aria-labelledby="later-title"
		tabindex="-1"
	>
		<div class="w-full max-w-md rounded-2xl border-4 border-black bg-white p-6">
			<h2 id="later-title" class="mb-2 text-2xl font-bold">fulfill later</h2>
			<p class="mb-4 text-sm text-gray-600">
				moves this order out of pending and into the "fulfill later" tab. only admins see the
				reason.
			</p>
			<label for="later-reason" class="mb-1 block text-sm font-bold">reason</label>
			<textarea
				id="later-reason"
				bind:value={laterInput}
				disabled={laterLoading}
				rows="3"
				maxlength="500"
				placeholder="e.g. fulfill when i'm back"
				class="mb-4 w-full rounded-lg border-2 border-black px-3 py-2 text-sm placeholder:text-gray-400 focus:border-dashed focus:outline-none"
			></textarea>
			<div class="flex gap-3">
				<button
					onclick={() => (showLater = false)}
					disabled={laterLoading}
					class="flex-1 cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
				>
					{$t.common.cancel}
				</button>
				<button
					onclick={() => saveLater(laterInput.trim())}
					disabled={laterLoading || !laterInput.trim()}
					class="flex-1 cursor-pointer rounded-full border-4 border-black bg-black px-4 py-2 font-bold text-white transition-all duration-200 hover:bg-gray-800 disabled:cursor-not-allowed disabled:opacity-50"
				>
					{laterLoading ? 'saving...' : 'save'}
				</button>
			</div>
		</div>
	</div>
{/if}

<!-- Delete Confirmation Modal -->
{#if confirmDelete && order}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && (confirmDelete = false)}
		onkeydown={(e) => e.key === 'Escape' && (confirmDelete = false)}
		role="dialog"
		tabindex="-1"
	>
		<div class="w-full max-w-md rounded-2xl border-4 border-black bg-white p-6">
			<h2 class="mb-4 text-2xl font-bold">delete order</h2>
			<p class="mb-2 text-gray-600">
				this will permanently delete the order for <span class="font-bold">@{order.username}</span>
				and remove associated refinery/roll/penalty records from their financial timeline. No refund or
				bonus will be issued.
			</p>
			<p class="mb-6 text-sm font-bold text-red-600">
				this action is destructive and cannot be undone from here.
			</p>
			<label for="confirm-reason" class="mb-2 block text-sm font-bold text-gray-700"
				>reason (min 3 chars)</label
			>
			<textarea
				id="confirm-reason"
				aria-describedby="confirm-reason-error"
				aria-required="true"
				aria-invalid={confirmReason.trim().length > 0 && confirmReason.trim().length < 3}
				bind:value={confirmReason}
				class="mb-2 w-full rounded-lg border-2 border-black px-4 py-2 focus:border-dashed focus:outline-none"
				rows="3"
				placeholder="brief reason for deleting this order (required)"
			></textarea>
			{#if confirmReason && confirmReason.trim().length > 0 && confirmReason.trim().length < 3}
				<p id="confirm-reason-error" class="mb-4 text-sm text-red-600">
					reason must be at least 3 characters
				</p>
			{:else}
				<div class="mb-4" aria-hidden="true"></div>
			{/if}
			<div class="flex gap-3">
				<button
					onclick={() => ((confirmDelete = false), (confirmReason = ''))}
					disabled={actionLoading}
					class="flex-1 cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
				>
					{$t.common.cancel}
				</button>
				<button
					onclick={() => {
						if (!confirmReason || confirmReason.trim().length < 3) return;
						deleteOrder();
					}}
					disabled={actionLoading}
					class="flex-1 cursor-pointer rounded-full border-4 border-red-600 bg-red-600 px-4 py-2 font-bold text-white transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
				>
					{actionLoading ? '...' : 'delete permanently'}
				</button>
			</div>
		</div>
	</div>
{/if}

{#if confirmUndo && order}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && closeUndo()}
		onkeydown={(e) => e.key === 'Escape' && closeUndo()}
		role="dialog"
		tabindex="-1"
	>
		<div class="w-full max-w-md rounded-2xl border-4 border-black bg-white p-6">
			<h2 class="mb-4 text-2xl font-bold">undo purchase</h2>
			<p class="mb-4 text-gray-600">
				cancels <span class="font-bold">{order.itemName}</span> for
				<span class="font-bold">@{order.username}</span> and refunds them.
			</p>

			{#if undoPreviewError}
				<p
					class="mb-4 rounded-lg border-2 border-red-600 bg-red-50 p-3 text-sm font-bold text-red-600"
				>
					{undoPreviewError}
				</p>
			{:else if !undoPreview}
				<p class="mb-4 text-sm text-gray-500">loading refund…</p>
			{:else}
				<div class="mb-4 rounded-lg border-2 border-black p-3 text-sm">
					<div class="flex justify-between">
						<span>{order.orderType === 'luck_win' ? 'roll cost' : 'price paid'}</span>
						<span class="font-bold">{undoPreview.rollRefund} scraps</span>
					</div>
					{#if undoPreview.upgradeRefund > 0}
						<div class="flex justify-between">
							<span>upgrades used on this win</span>
							<span class="font-bold">{undoPreview.upgradeRefund} scraps</span>
						</div>
					{/if}
					<div class="mt-2 flex justify-between border-t-2 border-black pt-2">
						<span class="font-bold">total refund</span>
						<span class="font-bold">{undoPreview.totalRefund} scraps</span>
					</div>
					<p class="mt-2 text-gray-500">
						{undoPreview.restock > 0
							? `+${undoPreview.restock} back into stock`
							: 'stock is unlimited, not changed'}{order.orderType === 'luck_win'
							? ', roll price and odds reset to before this win'
							: ''}
					</p>
				</div>
			{/if}

			{#if order.isFulfilled}
				<p class="mb-4 text-sm font-bold text-red-600">
					this order is already marked fulfilled. make sure it hasn't shipped.
				</p>
			{/if}

			<label for="undo-message" class="mb-2 block text-sm font-bold text-gray-700"
				>message to user (optional)</label
			>
			<textarea
				id="undo-message"
				bind:value={undoMessage}
				class="mb-2 w-full rounded-lg border-2 border-black px-4 py-2 focus:border-dashed focus:outline-none"
				rows="3"
				placeholder="e.g. this item is out of stock with our supplier, sorry!"
			></textarea>
			<p class="mb-4 text-xs text-gray-500">
				{order.slackId
					? 'sent as a slack dm along with the refund amount.'
					: 'this user has no slack id, so no dm will be sent.'}
			</p>

			<div class="flex gap-3">
				<button
					onclick={closeUndo}
					disabled={actionLoading}
					class="flex-1 cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
				>
					{$t.common.cancel}
				</button>
				<button
					onclick={undoOrder}
					disabled={actionLoading || !undoPreview}
					class="flex-1 cursor-pointer rounded-full border-4 border-black bg-black px-4 py-2 font-bold text-white transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
				>
					{actionLoading ? '...' : 'undo & refund'}
				</button>
			</div>
		</div>
	</div>
{/if}
