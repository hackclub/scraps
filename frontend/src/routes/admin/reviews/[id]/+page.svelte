<script lang="ts">
	import { safeUrl } from '$lib/safeUrl';
	import { onMount } from 'svelte';
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import {
		Check,
		X,
		Ban,
		Github,
		AlertTriangle,
		CheckCircle,
		XCircle,
		Info,
		Globe,
		RefreshCw,
		Bot,
		ArrowLeft,
		MessageSquare,
		ShieldAlert
	} from '@lucide/svelte';
	import ProjectPlaceholder from '$lib/components/ProjectPlaceholder.svelte';
	import Markdown from '$lib/components/Markdown.svelte';
	import TrustDot, { type TrustLevel } from '$lib/components/admin/TrustDot.svelte';
	import { getUser, requireLogin } from '$lib/auth-client';
	import { API_URL, serverConfig } from '$lib/config';
	import { formatHours, reviewerScoreMultiplier } from '$lib/utils';
	import { t } from '$lib/i18n';

	interface Review {
		id: number;
		action: string;
		feedbackForAuthor: string;
		internalJustification: string | null;
		reviewerName: string | null;
		reviewerAvatar: string | null;
		reviewerId: number;
		createdAt: string;
	}

	interface ProjectUser {
		id: number;
		username: string | null;
		email?: string;
		avatar: string | null;
		internalNotes: string | null;
	}

	interface OverlappingProject {
		id: number;
		name: string;
		hours: number;
	}

	interface Project {
		id: number;
		userId: number;
		name: string;
		description: string;
		image: string | null;
		githubUrl: string | null;
		playableUrl: string | null;
		hackatimeProject: string | null;
		status: string;
		hours: number;
		hoursOverride: number | null;
		tier: number;
		tierOverride: number | null;
		deleted: number | null;
		updateDescription: string | null;
		isReship: boolean;
		aiDescription: string | null;
		reviewerNotes: string | null;
		scrapsAwarded: number;
	}

	interface User {
		id: number;
		username: string;
		email: string;
		avatar: string | null;
		slackId: string | null;
		scraps: number;
		role: string;
	}

	let user = $state<User | null>(null);
	let project = $state<Project | null>(null);
	let projectUser = $state<ProjectUser | null>(null);
	let reviews = $state<Review[]>([]);
	let overlappingProjects = $state<OverlappingProject[]>([]);
	interface YswsDuplicate {
		id: string;
		ysws: string;
		playableUrl: string;
		codeUrl: string;
		matchType: string;
		hours: number | null;
	}

	let hackatimeUserId = $state<number | null>(null);
	let hackatimeTrustLevel = $state<TrustLevel | null>(null);
	let hackatimeBanned = $state(false);
	let hackatimeProjects = $state<
		{ name: string; hours: number; found: boolean; aiHours: number | null }[]
	>([]);
	let aiHoursKnown = $derived(hackatimeProjects.some((h) => h.found && h.aiHours != null));
	let aiHoursTotal = $derived(hackatimeProjects.reduce((s, h) => s + (h.aiHours ?? 0), 0));
	let hackatimeTotal = $derived(hackatimeProjects.reduce((s, h) => s + h.hours, 0));
	let nonAiHoursTotal = $derived(Math.max(0, hackatimeTotal - aiHoursTotal));
	const AI_HOURS_CREDIT = 1 / 3;
	let aiDeflation = $derived(aiHoursTotal * (1 - AI_HOURS_CREDIT));
	let yswsDuplicates = $state<YswsDuplicate[]>([]);
	let loading = $state(true);
	let submitting = $state(false);
	let savingNotes = $state(false);
	let error = $state<string | null>(null);
	let _scraps = $derived(user?.scraps ?? 0);

	let feedbackForAuthor = $state('');
	let internalJustification = $state('');
	let userInternalNotes = $state('');
	let projectInternalNotes = $state('');
	let savingProjectNotes = $state(false);
	let hoursOverride = $state<number | undefined>(undefined);
	let reviewerScore = $state(2);
	let isReship = $state(false);

	interface PreviousShip {
		approvedAt: string | null;
		reviewerName: string | null;
		reviewerScore: number | null;
		feedback: string | null;
		internalNote: string | null;
		approvedHours: number;
		scrapsAwarded: number;
		loggedHoursThen: number | null;
		loggedHoursNow: number;
		newHours: number | null;
	}
	let previousShip = $state<PreviousShip | null>(null);

	let deductedHours = $derived(
		overlappingProjects.reduce((sum: number, op: OverlappingProject) => sum + op.hours, 0)
	);
	// The pre-filled suggestion: logged hours minus overlap deductions.
	let suggestedHours = $derived(
		project ? Math.max(0, project.hours - deductedHours - aiDeflation) : 0
	);
	// The reviewer's "hours to approve": what scraps are granted on and what goes
	// to Airtable. Defaults to the suggestion until the reviewer edits it.
	let effectiveHours = $derived(hoursOverride ?? suggestedHours);

	$effect(() => {
		if (project && hoursOverride === undefined) {
			hoursOverride = suggestedHours;
		}
	});

	const SCRAPS_PER_HOUR = serverConfig.scrapsPerHour ?? 64;
	const FALLBACK_SCORE_MULTS = { floor: 0.5, neutral: 1.0, ceil: 2.0 };

	let isUpdate = $derived(project ? project.scrapsAwarded > 0 : false);
	let previewScoreMultiplier = $derived(
		reviewerScoreMultiplier(
			reviewerScore,
			serverConfig.reviewerScoreFloorMult ?? FALLBACK_SCORE_MULTS.floor,
			serverConfig.reviewerScoreNeutralMult ?? FALLBACK_SCORE_MULTS.neutral,
			serverConfig.reviewerScoreCeilMult ?? FALLBACK_SCORE_MULTS.ceil
		)
	);
	let previewScraps = $derived(
		Math.floor(effectiveHours * SCRAPS_PER_HOUR * previewScoreMultiplier)
	);
	let additionalScraps = $derived(
		project ? Math.max(0, previewScraps - project.scrapsAwarded) : previewScraps
	);

	interface BudgetSnapshot {
		targetDollarsPerHour: [number, number];
		scrapsPerDollar: number;
		approved: { hours: number; scrapsAwarded: number; payoutRollScraps: number };
		payoutRoll: { expectedMultiplier: number };
	}
	let budget = $state<BudgetSnapshot | null>(null);

	async function loadBudget() {
		try {
			const res = await fetch(`${API_URL}/admin/budget`, { credentials: 'include' });
			if (res.ok) budget = await res.json();
		} catch {
			budget = null;
		}
	}

	let macros = $state<{ id: number; shortName: string; body: string }[]>([]);

	async function loadMacros() {
		try {
			const res = await fetch(`${API_URL}/admin/review-macros`, { credentials: 'include' });
			if (res.ok) macros = await res.json();
		} catch {
			macros = [];
		}
	}

	function insertMacro(body: string) {
		const current = feedbackForAuthor.trimEnd();
		feedbackForAuthor = current ? `${current}\n\n${body}` : body;
	}

	let payoutPrediction = $derived.by(() => {
		const scrapsPerDollar = budget?.scrapsPerDollar ?? serverConfig.scrapsPerDollar ?? 12.8;
		const [lo, hi] = budget?.targetDollarsPerHour ?? [4.5, 5];
		const rollEv = budget?.payoutRoll?.expectedMultiplier ?? 1;
		const dollars = (additionalScraps * rollEv) / scrapsPerDollar;
		const projectRate = (SCRAPS_PER_HOUR * previewScoreMultiplier * rollEv) / scrapsPerDollar;
		const hoursDelta = isUpdate
			? previewScoreMultiplier > 0
				? additionalScraps / (SCRAPS_PER_HOUR * previewScoreMultiplier)
				: 0
			: effectiveHours;
		let eventBefore: number | null = null;
		let eventAfter: number | null = null;
		if (budget) {
			const h = budget.approved.hours;
			const committedDollars =
				(budget.approved.scrapsAwarded + (budget.approved.payoutRollScraps ?? 0)) / scrapsPerDollar;
			eventBefore = h > 0 ? committedDollars / h : null;
			eventAfter = h + hoursDelta > 0 ? (committedDollars + dollars) / (h + hoursDelta) : null;
		}
		const tone = (rate: number | null) =>
			rate == null
				? 'text-gray-700'
				: rate > hi
					? 'text-red-600'
					: rate < lo
						? 'text-yellow-600'
						: 'text-green-700';
		return { dollars, projectRate, eventBefore, eventAfter, lo, hi, tone, rollEv };
	});

	let hoursOverrideError = $derived(
		hoursOverride != null && hoursOverride < 0 ? 'Approved hours cannot be negative' : null
	);
	let hoursAboveLogged = $derived(
		!hoursOverrideError && hoursOverride != null && project != null && hoursOverride > project.hours + 1e-9
	);

	let confirmAction = $state<'approved' | 'denied' | 'permanently_rejected' | null>(null);
	let errorModal = $state<string | null>(null);
	let duplicateProjects = $state<{ id: number; name: string; username: string | null }[]>([]);
	let rejectionReason = $state('');

	let projectId = $derived(page.params.id);

	onMount(async () => {
		user = await getUser();
		if (!user) {
			requireLogin();
			return;
		}
		if (user.role !== 'admin' && user.role !== 'reviewer' && user.role !== 'creator') {
			goto('/dashboard');
			return;
		}
		loadBudget();
		loadMacros();

		try {
			const response = await fetch(`${API_URL}/admin/reviews/${projectId}`, {
				credentials: 'include'
			});
			if (response.ok) {
				const data = await response.json();
				if (data.error) {
					error = data.error;
					loading = false;
					return;
				}
				project = data.project;
				isReship = data.project?.isReship ?? false;
				previousShip = data.previousShip ?? null;
				projectUser = data.user;
				reviews = data.reviews || [];
				overlappingProjects = data.overlappingProjects || [];
				hackatimeUserId = data.hackatimeUserId ?? null;
				hackatimeTrustLevel = data.hackatimeTrustLevel ?? null;
				hackatimeBanned = data.hackatimeBanned || false;
				hackatimeProjects = data.hackatimeProjects ?? [];
				projectInternalNotes = data.projectInternalNotes || '';
				yswsDuplicates = data.yswsDuplicates || [];
				userInternalNotes = data.user?.internalNotes || '';

				// Check if project is deleted
				if (project?.deleted) {
					error = 'This project has been deleted';
				}
			}
		} catch (e) {
			console.error('Failed to fetch review:', e);
		} finally {
			loading = false;
		}
	});

	async function saveUserNotes() {
		if (!projectUser) return;
		savingNotes = true;
		try {
			await fetch(`${API_URL}/admin/users/${projectUser.id}/notes`, {
				method: 'PUT',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({ internalNotes: userInternalNotes })
			});
		} catch (e) {
			console.error('Failed to save notes:', e);
		} finally {
			savingNotes = false;
		}
	}

	async function saveProjectNotes() {
		if (!project) return;
		savingProjectNotes = true;
		try {
			await fetch(`${API_URL}/admin/projects/${project.id}/notes`, {
				method: 'PUT',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({ internalNotes: projectInternalNotes })
			});
		} catch (e) {
			console.error('Failed to save project notes:', e);
		} finally {
			savingProjectNotes = false;
		}
	}

	function requestConfirmation(action: 'approved' | 'denied' | 'permanently_rejected') {
		if (!feedbackForAuthor.trim() && action !== 'permanently_rejected') {
			error = 'Feedback for author is required';
			return;
		}
		if (!internalJustification.trim()) {
			error = 'Internal justification is required';
			return;
		}
		if (action === 'approved' && (reviewerScore < 1 || reviewerScore > 3)) {
			error = 'Reviewer score must be between 1 and 3';
			return;
		}
		if (action === 'permanently_rejected') {
			confirmAction = action;
			return;
		}
		submitReview(action);
	}

	function cancelConfirmation() {
		confirmAction = null;
	}

	async function submitReview(action = confirmAction, allowDuplicateCodeUrl = false) {
		if (!action) return;
		if (!feedbackForAuthor.trim() && action !== 'permanently_rejected') {
			error = 'Feedback for author is required';
			return;
		}
		if (!internalJustification.trim()) {
			error = 'Internal justification is required';
			return;
		}
		if (action === 'permanently_rejected' && !rejectionReason.trim()) {
			error = 'Reason shown to user is required for permanent rejection';
			return;
		}

		submitting = true;
		error = null;

		try {
			const response = await fetch(`${API_URL}/admin/reviews/${projectId}`, {
				method: 'POST',
				headers: { 'Content-Type': 'application/json' },
				credentials: 'include',
				body: JSON.stringify({
					decision: action,
					feedbackForAuthor,
					internalJustification: internalJustification || undefined,
					hoursOverride: hoursOverride !== undefined ? hoursOverride : undefined,
					reviewerScore: action === 'approved' ? reviewerScore : undefined,
					isReship,
					allowDuplicateCodeUrl,
					userInternalNotes: userInternalNotes || undefined,
					projectInternalNotes: projectInternalNotes,
					rejectionReason:
						action === 'permanently_rejected' && rejectionReason.trim()
							? rejectionReason.trim()
							: undefined
				})
			});

			const data = await response.json();
			if (data.duplicateCodeUrl) {
				duplicateProjects = data.duplicateProjects;
				return;
			}
			if (data.error) {
				errorModal = data.error;
				throw new Error(data.error);
			}

			goto('/admin/reviews');
		} catch (e) {
			duplicateProjects = [];
			error = e instanceof Error ? e.message : 'Failed to submit review';
		} finally {
			submitting = false;
			confirmAction = null;
		}
	}

	function getActionLabel(action: string) {
		switch (action) {
			case 'approved':
				return 'approve';
			case 'denied':
				return 'reject';
			case 'permanently_rejected':
				return 'permanently reject';
			default:
				return action;
		}
	}

	function getReviewIcon(action: string) {
		switch (action) {
			case 'approved':
				return CheckCircle;
			case 'denied':
				return AlertTriangle;
			case 'permanently_rejected':
			case 'scraps_unawarded':
				return XCircle;
			default:
				return Info;
		}
	}

	function getReviewIconColor(action: string) {
		switch (action) {
			case 'approved':
				return 'text-green-600';
			case 'denied':
				return 'text-yellow-600';
			case 'permanently_rejected':
			case 'scraps_unawarded':
				return 'text-red-600';
			default:
				return 'text-gray-600';
		}
	}

	function getStatusTag(status: string) {
		switch (status) {
			case 'shipped':
				return {
					label: 'approved',
					bg: 'bg-green-100',
					text: 'text-green-700',
					border: 'border-green-600'
				};
			case 'in_progress':
			case 'waiting_for_review':
				return {
					label: 'in progress',
					bg: 'bg-yellow-100',
					text: 'text-yellow-700',
					border: 'border-yellow-600'
				};
			case 'permanently_rejected':
				return {
					label: 'permanently rejected',
					bg: 'bg-red-100',
					text: 'text-red-700',
					border: 'border-red-600'
				};
			default:
				return {
					label: status.replace(/_/g, ' '),
					bg: 'bg-gray-100',
					text: 'text-gray-700',
					border: 'border-gray-600'
				};
		}
	}
</script>

<svelte:head>
	<title>review {project?.name || 'project'} - admin - scraps</title>
</svelte:head>

<div class="mx-auto max-w-4xl px-6 pt-24 pb-32 md:px-12 xl:max-w-7xl">
	{#if loading}
		<div class="py-12 text-center text-gray-500">{$t.common.loading}</div>
	{:else if !project}
		<div class="py-12 text-center">
			<p class="mb-4 text-xl text-gray-500">{$t.project.projectNotFound}</p>
			<a
				href="/admin/reviews"
				class="inline-flex cursor-pointer items-center gap-2 font-bold hover:underline"
			>
				<ArrowLeft size={20} />
				{$t.project.back}
			</a>
		</div>
	{:else if project.deleted}
		<div class="py-12 text-center">
			<p class="mb-2 text-xl text-gray-500">this project has been deleted</p>
			<p class="mb-4 text-gray-400">status: {project.status}</p>
			<a
				href="/admin/reviews"
				class="inline-flex cursor-pointer items-center gap-2 font-bold hover:underline"
			>
				<ArrowLeft size={20} />
				back to reviews
			</a>
		</div>
	{:else}
		{@const isReviewable = project.status === 'waiting_for_review'}
		{@const statusTag = getStatusTag(project.status)}

		<div class="xl:grid xl:grid-cols-[minmax(0,1fr)_22rem] xl:gap-x-8">
			<div class="min-w-0 xl:col-start-1 xl:row-start-1">
				<a
					href="/admin/reviews"
					class="mb-8 inline-flex cursor-pointer items-center gap-2 font-bold hover:underline"
				>
					<ArrowLeft size={20} />
					back to reviews
				</a>

				<!-- Hackatime Status Banners (admin-only) -->
				{#if hackatimeBanned}
					<div class="mb-6 rounded-2xl border-4 border-red-600 bg-red-50 p-4">
						<div class="flex items-center gap-3">
							<ShieldAlert size={20} class="text-red-600" />
							<div>
								<p class="font-bold text-red-800">hackatime banned</p>
								<p class="text-sm text-red-700">
									this user is banned on hackatime. they will be redirected to fraud.hackclub.com on
									login.
								</p>
							</div>
						</div>
					</div>
				{/if}

				<!-- YSWS Duplicate Banner -->
				{#if yswsDuplicates.length > 0}
					<div class="mb-6 rounded-2xl border-4 border-red-600 bg-red-50 p-4">
						<div class="flex items-center gap-3">
							<AlertTriangle size={20} class="text-red-600" />
							<div class="flex-1">
								<p class="font-bold text-red-800">
									submitted to {yswsDuplicates.length} other YSWS program{yswsDuplicates.length !==
									1
										? 's'
										: ''}
								</p>
								<p class="text-sm text-red-700">
									this project's URLs were found in the unified airtable under other YSWS programs
								</p>
							</div>
						</div>
						<div class="mt-3 space-y-2">
							{#each yswsDuplicates as dup}
								<div class="rounded-lg border-2 border-red-200 bg-white p-3">
									<div class="flex flex-wrap items-center gap-2">
										<span class="rounded-full bg-red-600 px-2 py-0.5 text-xs font-bold text-white"
											>submitted to: {dup.ysws}</span
										>
										<span class="rounded-full border-2 border-red-600 px-2 py-0.5 text-xs font-bold"
											>{dup.hours == null
												? 'hours not listed'
												: `${formatHours(dup.hours)}h submitted there`}</span
										>
										<span class="text-xs text-gray-500">matched by: {dup.matchType}</span>
									</div>
									{#if dup.codeUrl}
										<p class="mt-1 truncate text-sm">
											<span class="font-bold">code:</span>
											<a
												href={safeUrl(dup.codeUrl)}
												target="_blank"
												class="text-blue-600 hover:underline">{dup.codeUrl}</a
											>
										</p>
									{/if}
									{#if dup.playableUrl}
										<p class="truncate text-sm">
											<span class="font-bold">playable:</span>
											<a
												href={safeUrl(dup.playableUrl)}
												target="_blank"
												class="text-blue-600 hover:underline">{dup.playableUrl}</a
											>
										</p>
									{/if}
								</div>
							{/each}
						</div>
					</div>
				{/if}

				<!-- Status Banner (shown when project is not waiting for review) -->
				{#if !isReviewable}
					<div class="mb-6 rounded-2xl border-4 border-gray-400 bg-gray-100 p-4">
						<div class="flex items-center justify-between">
							<div class="flex items-center gap-3">
								<Info size={20} class="text-gray-500" />
								<div>
									<p class="font-bold text-gray-700">this project is not waiting for review</p>
									<p class="text-sm text-gray-500">status: {project.status}</p>
								</div>
							</div>
							<a
								href="/projects/{project.id}"
								class="font-bold text-gray-600 underline hover:text-black">view project</a
							>
						</div>
					</div>
				{/if}
				<!-- Project Image -->
				<div class="mb-6 h-64 w-full overflow-hidden rounded-2xl border-4 border-black md:h-80">
					{#if project.image}
						<img src={project.image} alt={project.name} class="h-full w-full object-cover" />
					{:else}
						<ProjectPlaceholder seed={project.id} />
					{/if}
				</div>

				<!-- Project Info -->
				<div class="mb-6 rounded-2xl border-4 border-black p-6">
					<div class="mb-2 flex items-start justify-between">
						<h1 class="text-3xl font-bold">{project.name}</h1>
						<span
							class="rounded-full border-2 px-3 py-1 text-sm font-bold {statusTag.bg} {statusTag.text} {statusTag.border}"
						>
							{statusTag.label}
						</span>
					</div>
					<Markdown content={project.description} class="mb-4 text-gray-600" />
					{#if project.updateDescription}
						<div class="mb-4 rounded-lg border-2 border-dashed border-gray-400 bg-gray-50 p-4">
							<p class="mb-1 flex items-center gap-1.5 text-sm font-bold text-gray-600">
								<RefreshCw size={14} />
								{$t.project.whatWasUpdated}
							</p>
							<p class="text-gray-700">{project.updateDescription}</p>
						</div>
					{/if}
					{#if project.aiDescription}
						<div class="mb-4 rounded-lg border-2 border-dashed border-purple-400 bg-purple-50 p-4">
							<p class="mb-1 flex items-center gap-1.5 text-sm font-bold text-purple-600">
								<Bot size={14} />
								{$t.project.aiWasUsed}
							</p>
							<p class="text-purple-700">{project.aiDescription}</p>
						</div>
					{/if}
					{#if project.reviewerNotes}
						<div class="mb-4 rounded-lg border-2 border-dashed border-blue-400 bg-blue-50 p-4">
							<p class="mb-1 flex items-center gap-1.5 text-sm font-bold text-blue-600">
								<MessageSquare size={14} />
								notes from author
							</p>
							<p class="text-blue-700">{project.reviewerNotes}</p>
						</div>
					{/if}
					{#if deductedHours > 0}
						<div class="flex flex-wrap items-center gap-3 text-sm">
							<span
								class="rounded-full border-2 border-yellow-500 bg-yellow-100 px-3 py-1 font-bold text-yellow-800"
								>−{formatHours(deductedHours)}h overlap</span
							>
						</div>
					{/if}

					{#if hackatimeProjects.length > 0}
						<div class="mt-4 rounded-lg border-2 border-black bg-gray-50 p-4">
							<p class="mb-2 text-sm font-bold">hackatime projects attached</p>
							<ul class="space-y-1 text-sm">
								{#each hackatimeProjects as hp}
									<li class="flex items-center justify-between gap-2">
										<span class="font-mono">{hp.name}</span>
										{#if hp.found}
											<span class="font-bold">
												{formatHours(hp.hours)}h
												{#if hp.aiHours != null}
													<span class="font-normal text-gray-500"
														>({formatHours(Math.max(0, hp.hours - hp.aiHours))}h non-ai,
														<span class={hp.aiHours > 0 ? 'text-orange-600' : ''}
															>{formatHours(hp.aiHours)}h ai</span
														>)</span
													>
												{/if}
											</span>
										{:else}
											<span class="text-red-600">not found on hackatime</span>
										{/if}
									</li>
								{/each}
								<li
									class="mt-1 flex items-center justify-between gap-2 border-t-2 border-black pt-1 font-bold"
								>
									<span>total</span>
									<span>{formatHours(hackatimeTotal)}h</span>
								</li>
								{#if aiHoursKnown}
									<li class="flex items-center justify-between gap-2">
										<span>non-ai coding</span>
										<span>{formatHours(nonAiHoursTotal)}h</span>
									</li>
									<li
										class="flex items-center justify-between gap-2 {aiHoursTotal > 0
											? 'font-bold text-orange-600'
											: 'text-gray-500'}"
									>
										<span>labeled as ai coding</span>
										<span>{formatHours(aiHoursTotal)}h</span>
									</li>
									{#if aiHoursTotal > 0}
										<li
											class="mt-1 flex items-center justify-between gap-2 border-t-2 border-black pt-1 font-bold"
										>
											<span
												>counted <span class="font-normal text-gray-500"
													>(non-ai + ⅓ ai = {formatHours(nonAiHoursTotal)} + {formatHours(
														aiHoursTotal * AI_HOURS_CREDIT
													)})</span
												></span
											>
											<span>{formatHours(nonAiHoursTotal + aiHoursTotal * AI_HOURS_CREDIT)}h</span>
										</li>
									{/if}
								{/if}
							</ul>
						</div>
					{/if}

					{#if overlappingProjects.length > 0}
						<div class="mt-4 rounded-lg border-2 border-dashed border-yellow-500 bg-yellow-50 p-4">
							<p class="mb-2 flex items-center gap-1.5 text-sm font-bold text-yellow-700">
								<AlertTriangle size={14} />
								shared hackatime project: hours will be deducted
							</p>
							<p class="mb-2 text-sm text-yellow-700">
								this project shares a hackatime project with other shipped projects. hours from
								those projects will be subtracted when calculating scraps.
							</p>
							<ul class="mb-3 space-y-1 text-sm text-yellow-800">
								{#each overlappingProjects as op}
									<li class="flex items-center gap-2">
										<span>•</span>
										<a href="/projects/{op.id}" class="font-bold underline">{op.name}</a>
										<span>| {formatHours(op.hours)}h</span>
									</li>
								{/each}
							</ul>
							<div class="flex flex-wrap gap-3 text-sm font-bold">
								<span
									class="rounded-full border-2 border-yellow-600 bg-yellow-100 px-3 py-1 text-yellow-800"
								>
									logged: {formatHours(project.hours)}h
								</span>
								<span
									class="rounded-full border-2 border-yellow-600 bg-yellow-100 px-3 py-1 text-yellow-800"
								>
									overlap: -{formatHours(deductedHours)}h
								</span>
								<span class="rounded-full border-2 border-black bg-yellow-200 px-3 py-1 text-black">
									suggested: {formatHours(suggestedHours)}h
								</span>
							</div>
						</div>
					{/if}

					{#if isUpdate}
						<div class="mt-4 rounded-lg border-2 border-dashed border-blue-500 bg-blue-50 p-4">
							<p class="mb-2 flex items-center gap-1.5 text-sm font-bold text-blue-700">
								<RefreshCw size={14} />
								update: scraps preview
							</p>
							<p class="mb-2 text-sm text-blue-700">
								this is an updated project. previously awarded scraps will be subtracted from the
								new total.
							</p>
							{#if previousShip}
								<div
									class="mb-3 rounded-lg border-2 border-blue-600 bg-white p-3 text-sm text-blue-900"
								>
									<p class="mb-2 font-bold">
										last approved
										{#if previousShip.approvedAt}
											{new Date(previousShip.approvedAt).toLocaleString()}
										{/if}
										{#if previousShip.reviewerName}
											by {previousShip.reviewerName}
										{/if}
									</p>
									<div class="mb-2 flex flex-wrap gap-2 font-bold">
										<span class="rounded-full border-2 border-blue-600 bg-blue-100 px-3 py-1">
											approved: {formatHours(previousShip.approvedHours)}h
										</span>
										<span class="rounded-full border-2 border-blue-600 bg-blue-100 px-3 py-1">
											earned: {previousShip.scrapsAwarded} scraps
										</span>
										{#if previousShip.reviewerScore != null}
											<span class="rounded-full border-2 border-blue-600 bg-blue-100 px-3 py-1">
												score: {previousShip.reviewerScore.toFixed(1)}
											</span>
										{/if}
										{#if previousShip.loggedHoursThen != null && previousShip.newHours != null}
											<span
												class="rounded-full border-2 border-black bg-blue-200 px-3 py-1 text-black"
											>
												logged: {formatHours(previousShip.loggedHoursThen)}h → {formatHours(
													previousShip.loggedHoursNow
												)}h ({previousShip.newHours >= 0 ? '+' : ''}{formatHours(
													previousShip.newHours
												)}h new)
											</span>
										{:else}
											<span
												class="rounded-full border-2 border-yellow-600 bg-yellow-100 px-3 py-1 text-yellow-800"
											>
												logged at approval: unknown (now {formatHours(
													previousShip.loggedHoursNow
												)}h). check the last internal note for cuts
											</span>
										{/if}
									</div>
									{#if previousShip.feedback}
										<p class="mb-1 text-blue-800">
											<strong>approval message:</strong>
											{previousShip.feedback}
										</p>
									{/if}
									{#if previousShip.internalNote}
										<p class="text-gray-600">
											<strong>internal note:</strong>
											{previousShip.internalNote}
										</p>
									{/if}
								</div>
							{/if}
							<div class="flex flex-wrap gap-3 text-sm font-bold">
								<span
									class="rounded-full border-2 border-blue-600 bg-blue-100 px-3 py-1 text-blue-800"
								>
									previously awarded: {project.scrapsAwarded} scraps
								</span>
								<span
									class="rounded-full border-2 border-blue-600 bg-blue-100 px-3 py-1 text-blue-800"
								>
									new total: {previewScraps} scraps ({formatHours(effectiveHours)}h × score {reviewerScore.toFixed(
										1
									)})
								</span>
								<span class="rounded-full border-2 border-black bg-blue-200 px-3 py-1 text-black">
									additional: +{additionalScraps} scraps
								</span>
							</div>
						</div>
					{/if}

					<div class="mt-4 flex flex-wrap gap-3">
						{#if project.githubUrl}
							<a
								href={safeUrl(project.githubUrl)}
								target="_blank"
								rel="noopener noreferrer"
								class="inline-flex cursor-pointer items-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed"
							>
								<Github size={18} />
								<span>repo</span>
							</a>
						{:else}
							<span
								class="inline-flex cursor-not-allowed items-center gap-2 rounded-full border-4 border-dashed border-gray-300 px-4 py-2 font-bold text-gray-400"
							>
								<Github size={18} />
								<span>repo</span>
							</span>
						{/if}
						{#if project.playableUrl}
							<a
								href={safeUrl(project.playableUrl)}
								target="_blank"
								rel="noopener noreferrer"
								class="inline-flex cursor-pointer items-center gap-2 rounded-full border-4 border-solid border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed"
							>
								<Globe size={18} />
								<span>demo link</span>
							</a>
						{:else}
							<span
								class="inline-flex cursor-not-allowed items-center gap-2 rounded-full border-4 border-dashed border-gray-300 px-4 py-2 font-bold text-gray-400"
							>
								<Globe size={18} />
								<span>demo link</span>
							</span>
						{/if}
						{#if hackatimeUserId}
							<a
								href="https://telescreen.hackclub.com/workbench/hackatime/overview?u={hackatimeUserId}&p={encodeURIComponent(
									hackatimeProjects.map((h) => h.name).join(',')
								)}"
								target="_blank"
								rel="noopener noreferrer"
								class="inline-flex cursor-pointer items-center gap-2 rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed"
							>
								<ShieldAlert size={18} />
								<span>telescreen</span>
							</a>
						{/if}
					</div>

					<!-- User Info (clickable) -->
					{#if projectUser}
						<a
							href="/admin/users/{projectUser.id}"
							class="-mx-6 mt-6 -mb-6 flex cursor-pointer items-center gap-4 border-t-2 border-gray-200 px-6 pt-6 pb-6 transition-all hover:bg-gray-50"
						>
							{#if projectUser.avatar}
								<img
									src={projectUser.avatar}
									alt=""
									class="h-12 w-12 rounded-full border-2 border-black"
								/>
							{:else}
								<div class="h-12 w-12 rounded-full border-2 border-black bg-gray-200"></div>
							{/if}
							<div class="flex-1">
								<div class="flex flex-wrap items-center gap-2">
									<p class="font-bold">{projectUser.username || 'unknown'}</p>
									<TrustDot level={hackatimeTrustLevel} />
								</div>
								{#if projectUser.email}
									<p class="text-sm text-gray-500">{projectUser.email}</p>
								{/if}
							</div>
							<span class="text-sm text-gray-500">view profile →</span>
						</a>
					{/if}
				</div>

				<!-- Previous Reviews -->
				{#if reviews.length > 0}
					<div class="mb-6 rounded-2xl border-4 border-black p-6">
						<h2 class="mb-4 text-xl font-bold">previous reviews</h2>
						<div class="space-y-4">
							{#each [...reviews].sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime()) as review}
								{@const ReviewIcon = getReviewIcon(review.action)}
								<div
									class="rounded-lg border-2 border-black p-4 transition-all duration-200 hover:border-dashed"
								>
									<div class="mb-2 flex items-center justify-between">
										<a
											href="/admin/users/{review.reviewerId}"
											class="flex cursor-pointer items-center gap-2 transition-all duration-200 hover:opacity-80"
										>
											{#if review.reviewerAvatar}
												<img
													src={review.reviewerAvatar}
													alt=""
													class="h-6 w-6 rounded-full border-2 border-black"
												/>
											{:else}
												<div class="h-6 w-6 rounded-full border-2 border-black bg-gray-200"></div>
											{/if}
											<ReviewIcon size={18} class={getReviewIconColor(review.action)} />
											<span class="font-bold">{review.reviewerName || $t.project.reviewer}</span>
										</a>
										<div class="flex items-center gap-2">
											<span
												class="rounded border px-2 py-1 text-xs font-bold {review.action ===
												'approved'
													? 'border-green-600 bg-green-100 text-green-700'
													: review.action === 'denied'
														? 'border-yellow-600 bg-yellow-100 text-yellow-700'
														: 'border-red-600 bg-red-100 text-red-700'}"
											>
												{review.action === 'permanently_rejected'
													? 'rejected'
													: review.action === 'scraps_unawarded'
														? 'scraps unawarded'
														: review.action}
											</span>
											<span class="text-xs text-gray-500">
												{new Date(review.createdAt).toLocaleString()}
											</span>
										</div>
									</div>
									<p class="mb-2 text-sm text-gray-700">
										<strong>Feedback:</strong>
										{review.feedbackForAuthor}
									</p>
									{#if review.internalJustification}
										<p class="text-sm text-gray-500">
											<strong>Internal:</strong>
											{review.internalJustification}
										</p>
									{/if}
								</div>
							{/each}
						</div>
					</div>
				{/if}

				{#if error && isReviewable}
					<div class="mb-6 rounded-lg border-2 border-red-500 bg-red-100 p-4 text-red-700">
						{error}
					</div>
				{/if}
			</div>

			<aside class="xl:sticky xl:top-24 xl:col-start-2 xl:row-span-2 xl:row-start-1 xl:self-start">
				<!-- Project Internal Notes Section (always interactive) -->
				<div class="mb-6 rounded-2xl border-4 border-black bg-white p-6">
					<h2 class="mb-4 text-xl font-bold">project internal notes</h2>
					<textarea
						bind:value={projectInternalNotes}
						spellcheck="true"
						lang="en"
						rows="5"
						placeholder="Notes about this project (visible to reviewers only)"
						class="w-full resize-none rounded-lg border-2 border-black bg-white px-4 py-2 focus:border-dashed focus:outline-none"
					></textarea>
					<div class="mt-3 flex items-center justify-between">
						<p class="text-xs text-gray-500">attached to this project only</p>
						<button
							onclick={saveProjectNotes}
							disabled={savingProjectNotes}
							class="cursor-pointer rounded-full bg-black px-4 py-2 text-sm font-bold text-white transition-all duration-200 hover:bg-gray-800 disabled:opacity-50"
						>
							{savingProjectNotes ? $t.common.saving : 'save notes'}
						</button>
					</div>
				</div>

				<!-- User Internal Notes Section (always interactive) -->
				{#if projectUser}
					<div class="mb-6 rounded-2xl border-4 border-black bg-white p-6">
						<h2 class="mb-4 text-xl font-bold">user internal notes</h2>
						<textarea
							bind:value={userInternalNotes}
							spellcheck="true"
							lang="en"
							rows="5"
							placeholder="Notes about this user (visible to reviewers only)"
							class="w-full resize-none rounded-lg border-2 border-black bg-white px-4 py-2 focus:border-dashed focus:outline-none"
						></textarea>
						<div class="mt-3 flex items-center justify-between">
							<p class="text-xs text-gray-500">
								these notes persist across all reviews for this user
							</p>
							<button
								onclick={saveUserNotes}
								disabled={savingNotes}
								class="cursor-pointer rounded-full bg-black px-4 py-2 text-sm font-bold text-white transition-all duration-200 hover:bg-gray-800 disabled:opacity-50"
							>
								{savingNotes ? $t.common.saving : 'save notes'}
							</button>
						</div>
					</div>
				{/if}
			</aside>

			<!-- Review-only sections (sold-out effect when not reviewable) -->
			<div
				class="relative min-w-0 xl:col-start-1 xl:row-start-2 {!isReviewable
					? 'pointer-events-none opacity-50 grayscale select-none'
					: ''}"
			>
				<!-- Review Form -->
				<div class="rounded-2xl border-4 border-black p-6">
					<h2 class="mb-4 text-xl font-bold">submit review</h2>
					<div class="space-y-4">
						<label class="flex cursor-pointer items-center gap-3">
							<input
								type="checkbox"
								bind:checked={isReship}
								class="h-5 w-5 cursor-pointer accent-black"
							/>
							<span class="text-sm font-bold"
								>reship <span class="font-normal text-gray-500"
									>(this project was shipped before: drives the Airtable hours justification)</span
								></span
							>
						</label>

						<div>
							<label class="mb-1 block text-sm font-bold"
								>hours to approve <span class="font-normal text-gray-500"
									>(logged {formatHours(project.hours)}h{#if deductedHours > 0}, −{formatHours(
											deductedHours
										)}h overlap{/if}{#if aiDeflation > 0}, −{formatHours(aiDeflation)}h ai (⅔ of {formatHours(
											aiHoursTotal
										)}h){/if} → suggested {formatHours(suggestedHours)}h)</span
								></label
							>
							<input
								type="number"
								step="0.1"
								min="0"
								bind:value={hoursOverride}
								class="w-full rounded-lg border-2 px-4 py-2 focus:border-dashed focus:outline-none {hoursOverrideError
									? 'border-red-500'
									: hoursAboveLogged
										? 'border-yellow-500'
										: 'border-black'}"
							/>
							{#if hoursOverrideError}
								<p class="mt-1 text-sm text-red-500">{hoursOverrideError}</p>
							{:else if hoursAboveLogged}
								<p class="mt-1 text-sm text-yellow-700">
									more than logged ({formatHours(project.hours)}h): +{formatHours(
										(hoursOverride ?? 0) - project.hours
									)}h. explain why in the internal justification.
								</p>
							{/if}
							{#if aiDeflation > 0}
								<p class="mt-1 text-sm text-orange-600">
									hours deflated by {formatHours(aiDeflation)}h because of the ⅓ ai rule ({formatHours(
										aiHoursTotal
									)}h ai coding → {formatHours(aiHoursTotal * AI_HOURS_CREDIT)}h counted). you can still
									change the number.
								</p>
							{/if}
						</div>

						<div>
							<label class="mb-1 block text-sm font-bold">
								reviewer score: {reviewerScore.toFixed(1)} <span class="text-red-500">*</span>
								<span class="text-gray-400"
									>(2 is neutral: ×{previewScoreMultiplier.toFixed(2)})</span
								>
							</label>
							<input
								type="range"
								min="1"
								max="3"
								step="0.1"
								bind:value={reviewerScore}
								class="w-full"
							/>
							<p class="mt-1 text-xs text-gray-500">
								start at 2 (a solid, complete project) and move from there. aim for an overall
								average around 1.9: roughly 2 in 5 projects below 2, 1 in 5 above, and 3s rare (~1
								in 20). be strictest on long projects.
							</p>
						</div>

						<div class="rounded-xl border-2 border-black bg-gray-50 p-4">
							<p class="mb-3 text-sm font-bold">predicted payout</p>
							<div class="grid grid-cols-1 gap-3 text-sm sm:grid-cols-3">
								<div>
									<p class="text-gray-500">
										{isUpdate ? 'this update adds' : 'this approval costs'}
									</p>
									<p class="text-xl font-bold">
										${payoutPrediction.dollars.toFixed(2)}
									</p>
									<p class="text-xs text-gray-500">
										{additionalScraps} scraps × bonus roll avg ×{payoutPrediction.rollEv.toFixed(2)}
									</p>
								</div>
								<div>
									<p class="text-gray-500">this project's rate</p>
									<p
										class="text-xl font-bold {payoutPrediction.tone(payoutPrediction.projectRate)}"
									>
										${payoutPrediction.projectRate.toFixed(2)}/h
									</p>
									<p class="text-xs text-gray-500">
										target ${payoutPrediction.lo}–{payoutPrediction.hi}/h overall
									</p>
								</div>
								<div>
									<p class="text-gray-500">event-wide after approving</p>
									{#if budget}
										<p
											class="text-xl font-bold {payoutPrediction.tone(payoutPrediction.eventAfter)}"
										>
											{payoutPrediction.eventAfter == null
												? '—'
												: `$${payoutPrediction.eventAfter.toFixed(2)}/h`}
										</p>
										<p class="text-xs text-gray-500">
											now {payoutPrediction.eventBefore == null
												? 'no approved hours'
												: `$${payoutPrediction.eventBefore.toFixed(2)}/h`}
										</p>
									{:else}
										<p class="text-xs text-gray-500">budget unavailable</p>
									{/if}
								</div>
							</div>
							<p class="mt-3 text-xs text-gray-500">
								one project above target is fine: what has to land in range is the event-wide number
								(project payouts incl. bonus-roll results; onboarding bonuses are tracked on the
								budget page). the bonus roll averages ×{payoutPrediction.rollEv.toFixed(2)} when users
								play it well, so it adds swing, not cost.
							</p>
						</div>

						<div>
							<label class="mb-1 block text-sm font-bold"
								>internal justification <span class="text-red-500">*</span></label
							>
							<textarea
								bind:value={internalJustification}
								spellcheck="true"
								lang="en"
								rows="6"
								placeholder="Internal notes about this review decision"
								class="w-full resize-y rounded-lg border-2 border-black px-4 py-2 focus:border-dashed focus:outline-none"
							></textarea>
							<p class="mt-1 text-xs text-gray-500">
								never shown to the user: synced to Airtable as the override justification
							</p>
						</div>

						<div>
							<label class="mb-1 block text-sm font-bold">
								feedback for author <span class="text-red-500">*</span>
								<span class="text-gray-400">(not required for permanent rejection)</span>
							</label>
							{#if macros.length > 0}
								<div class="mb-2 flex flex-wrap items-center gap-2">
									<span class="text-xs text-gray-500">macros:</span>
									{#each macros as m (m.id)}
										<button
											type="button"
											onclick={() => insertMacro(m.body)}
											title={m.body}
											class="cursor-pointer rounded-full border-2 border-black px-3 py-0.5 text-xs font-bold transition-all hover:border-dashed hover:bg-gray-100"
										>
											+ {m.shortName}
										</button>
									{/each}
									{#if user?.role === 'admin' || user?.role === 'creator'}
										<a href="/admin/macros" class="text-xs text-gray-500 underline">manage</a>
									{/if}
								</div>
							{:else if user?.role === 'admin' || user?.role === 'creator'}
								<p class="mb-2 text-xs text-gray-500">
									no macros yet: <a href="/admin/macros" class="underline"
										>add common rejection reasons</a
									>
								</p>
							{/if}
							<textarea
								bind:value={feedbackForAuthor}
								spellcheck="true"
								lang="en"
								rows="4"
								placeholder="Shown to the project author on approval (in the payout flow) or via Slack DM on denial."
								class="w-full resize-none rounded-lg border-2 border-black px-4 py-2 focus:border-dashed focus:outline-none"
							></textarea>
						</div>

						<div class="flex gap-3 pt-4">
							<button
								onclick={() => requestConfirmation('approved')}
								disabled={submitting || !!hoursOverrideError || !isReviewable}
								class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black bg-green-600 px-4 py-3 font-bold text-white transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
							>
								<Check size={20} />
								<span>approve</span>
							</button>
							<button
								onclick={() => requestConfirmation('denied')}
								disabled={submitting || !!hoursOverrideError || !isReviewable}
								class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black bg-yellow-500 px-4 py-3 font-bold text-white transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
							>
								<X size={20} />
								<span>reject</span>
							</button>
							<button
								onclick={() => requestConfirmation('permanently_rejected')}
								disabled={submitting || !!hoursOverrideError || !isReviewable}
								class="flex flex-1 cursor-pointer items-center justify-center gap-2 rounded-full border-4 border-black bg-red-600 px-4 py-3 font-bold text-white transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
							>
								<Ban size={20} />
								<span>permanently reject</span>
							</button>
						</div>
					</div>
				</div>
			</div>
		</div>
	{/if}
</div>

<!-- Confirmation Modal -->
{#if confirmAction}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && cancelConfirmation()}
		onkeydown={(e) => e.key === 'Escape' && cancelConfirmation()}
		role="dialog"
		tabindex="-1"
	>
		<div class="w-full max-w-md rounded-2xl border-4 border-black bg-white p-6">
			<h2 class="mb-4 text-2xl font-bold">confirm {getActionLabel(confirmAction)}</h2>
			<p class="mb-6 text-gray-600">
				are you sure you want to <strong>{getActionLabel(confirmAction)}</strong> this project?
				{#if confirmAction === 'permanently_rejected'}
					<span class="mt-2 block text-red-600">this action cannot be undone.</span>
				{/if}
			</p>
			{#if confirmAction === 'permanently_rejected'}
				<div class="mb-4">
					<label class="mb-1 block text-sm font-bold" for="rejection-reason-box">
						message to send to user <span class="text-red-500">*</span>
					</label>
					<textarea
						id="rejection-reason-box"
						bind:value={rejectionReason}
						spellcheck="true"
						lang="en"
						rows="3"
						placeholder="This will be sent to the user via Slack DM."
						class="w-full resize-none rounded-lg border-2 border-black px-4 py-2 focus:border-dashed focus:outline-none"
					></textarea>
				</div>
			{/if}
			<div class="flex gap-3">
				<button
					onclick={cancelConfirmation}
					disabled={submitting}
					class="flex-1 cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:opacity-50"
				>
					{$t.common.cancel}
				</button>
				<button
					onclick={() => submitReview()}
					disabled={submitting ||
						(confirmAction === 'permanently_rejected' && !rejectionReason.trim())}
					class="flex-1 cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50 {confirmAction ===
					'approved'
						? 'bg-green-600 text-white'
						: confirmAction === 'denied'
							? 'bg-yellow-500 text-white'
							: 'bg-red-600 text-white'}"
				>
					{submitting ? 'submitting...' : getActionLabel(confirmAction)}
				</button>
			</div>
		</div>
	</div>
{/if}

{#if duplicateProjects.length > 0}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && !submitting && (duplicateProjects = [])}
		onkeydown={(e) => e.key === 'Escape' && !submitting && (duplicateProjects = [])}
		role="dialog"
		tabindex="-1"
	>
		<div class="w-full max-w-md rounded-2xl border-4 border-black bg-white p-6">
			<div class="mb-4 flex items-center gap-3">
				<AlertTriangle size={28} class="shrink-0 text-yellow-600" />
				<h2 class="text-2xl font-bold">code url already shipped</h2>
			</div>
			<p class="mb-3 text-gray-700">this code url was already shipped by someone else:</p>
			<ul class="mb-4 space-y-2">
				{#each duplicateProjects as duplicate (duplicate.id)}
					<li>
						<a
							href="/admin/projects/{duplicate.id}"
							target="_blank"
							rel="noopener noreferrer"
							class="font-bold break-words underline">{duplicate.name}</a
						>
						<span class="text-gray-500">by {duplicate.username ?? 'unknown'}</span>
					</li>
				{/each}
			</ul>
			<p class="mb-6 text-gray-700">
				only approve if they worked on it together. this person will be paid for the {formatHours(
					effectiveHours
				)}h you're approving.
			</p>
			<div class="flex gap-3">
				<button
					onclick={() => (duplicateProjects = [])}
					disabled={submitting}
					class="flex-1 cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed disabled:opacity-50"
				>
					{$t.common.cancel}
				</button>
				<button
					onclick={() => submitReview('approved', true)}
					disabled={submitting}
					class="flex-1 cursor-pointer rounded-full border-4 border-black bg-green-600 px-4 py-2 font-bold text-white transition-all duration-200 hover:border-dashed disabled:cursor-not-allowed disabled:opacity-50"
				>
					{submitting ? 'submitting...' : 'approve anyway'}
				</button>
			</div>
		</div>
	</div>
{/if}

<!-- Error Modal -->
{#if errorModal}
	<div
		class="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4"
		onclick={(e) => e.target === e.currentTarget && (errorModal = null)}
		onkeydown={(e) => e.key === 'Escape' && (errorModal = null)}
		role="dialog"
		tabindex="-1"
	>
		<div class="w-full max-w-md rounded-2xl border-4 border-red-600 bg-white p-6">
			<div class="mb-4 flex items-center gap-3">
				<AlertTriangle size={28} class="text-red-600" />
				<h2 class="text-2xl font-bold text-red-600">error</h2>
			</div>
			<p class="mb-6 text-gray-700">{errorModal}</p>
			<button
				onclick={() => (errorModal = null)}
				class="w-full cursor-pointer rounded-full border-4 border-black px-4 py-2 font-bold transition-all duration-200 hover:border-dashed"
			>
				ok
			</button>
		</div>
	</div>
{/if}
