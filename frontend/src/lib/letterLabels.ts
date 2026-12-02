import type { ShippingAddress } from '$lib/address';

export type LetterAddress = { [K in keyof ShippingAddress]: ShippingAddress[K] | null };

export const RETURN_ADDRESS = [
	'Chanmin K',
	'212 Battery St Ste 3',
	'Burlington VT 05401-5282',
	'USA'
];

const DPI = 300;
const ENV_W_IN = 6;
const ENV_H_IN = 4;
const pt = (points: number) => (points / 72) * DPI;
const inch = (inches: number) => inches * DPI;

let flagPromise: Promise<HTMLImageElement | null> | null = null;

function loadFlag(): Promise<HTMLImageElement | null> {
	flagPromise ??= new Promise((resolve) => {
		const img = new Image();
		img.onload = () => resolve(img);
		img.onerror = () => resolve(null);
		img.src = '/flag-standalone-bw.png';
	});
	return flagPromise;
}

export function recipientLines(a: LetterAddress): string[] {
	const locality = [a.city, [a.state, a.postalCode].filter(Boolean).join(' ')]
		.filter(Boolean)
		.join(' ');
	return [
		`${a.firstName ?? ''} ${a.lastName ?? ''}`.trim(),
		a.address1,
		a.address2,
		locality,
		a.country
	]
		.map((l) => (l ?? '').trim().toUpperCase())
		.filter(Boolean);
}

function wrap(ctx: CanvasRenderingContext2D, line: string, maxWidth: number): string[] {
	const words = line.split(/\s+/);
	const out: string[] = [];
	let current = '';
	for (const word of words) {
		const next = current ? `${current} ${word}` : word;
		if (ctx.measureText(next).width <= maxWidth || !current) current = next;
		else {
			out.push(current);
			current = word;
		}
	}
	if (current) out.push(current);
	return out;
}

function drawEnvelope(lines: string[], flag: HTMLImageElement | null): HTMLCanvasElement {
	const canvas = document.createElement('canvas');
	canvas.width = inch(ENV_W_IN);
	canvas.height = inch(ENV_H_IN);
	const ctx = canvas.getContext('2d')!;
	ctx.fillStyle = '#fff';
	ctx.fillRect(0, 0, canvas.width, canvas.height);
	ctx.fillStyle = '#000';
	ctx.textBaseline = 'top';

	const margin = inch(0.3);
	ctx.font = `${pt(8)}px Helvetica, Arial, sans-serif`;
	RETURN_ADDRESS.forEach((l, i) => ctx.fillText(l, margin, margin + i * pt(8) * 1.3));

	const stampW = inch(0.85);
	const stampH = inch(1.0);
	const stampX = canvas.width - margin - stampW;
	ctx.save();
	ctx.setLineDash([pt(3), pt(2)]);
	ctx.lineWidth = pt(0.75);
	ctx.strokeRect(stampX, margin, stampW, stampH);
	ctx.restore();
	ctx.font = `${pt(6)}px Helvetica, Arial, sans-serif`;
	ctx.textAlign = 'center';
	ctx.fillText('STAMP', stampX + stampW / 2, margin + stampH / 2 - pt(7));
	ctx.fillText('HERE', stampX + stampW / 2, margin + stampH / 2 + pt(1));
	ctx.textAlign = 'left';

	if (flag) {
		const flagW = inch(0.75);
		const flagH = (flag.naturalHeight / flag.naturalWidth) * flagW;
		ctx.drawImage(flag, margin, canvas.height - margin - flagH, flagW, flagH);
	}

	const size = pt(11);
	ctx.font = `bold ${size}px Helvetica, Arial, sans-serif`;
	const maxWidth = inch(3.6);
	const wrapped = lines.flatMap((l) => wrap(ctx, l, maxWidth));
	const lineH = size * 1.25;
	const blockW = Math.max(...wrapped.map((l) => ctx.measureText(l).width));
	const blockH = wrapped.length * lineH;
	const x = Math.max(inch(1.6), (canvas.width - blockW) / 2);
	const y = canvas.height * 0.55 - blockH / 2;
	wrapped.forEach((l, i) => ctx.fillText(l, x, y + i * lineH));

	return canvas;
}

function rotated(canvas: HTMLCanvasElement): HTMLCanvasElement {
	const out = document.createElement('canvas');
	out.width = canvas.height;
	out.height = canvas.width;
	const ctx = out.getContext('2d')!;
	ctx.translate(out.width, 0);
	ctx.rotate(Math.PI / 2);
	ctx.drawImage(canvas, 0, 0);
	return out;
}

const SLOTS = [
	{ x: 0.25, y: 0.5, w: 4, h: 6, rotate: true },
	{ x: 4.25, y: 0.5, w: 4, h: 6, rotate: true },
	{ x: 1.25, y: 6.75, w: 6, h: 4, rotate: false }
];

export async function downloadLetterLabels(addresses: LetterAddress[], filename: string) {
	if (addresses.length === 0) return;
	const [{ jsPDF }, flag] = await Promise.all([import('jspdf'), loadFlag()]);
	const pdf = new jsPDF({ unit: 'in', format: 'letter', orientation: 'portrait' });
	addresses.forEach((address, i) => {
		const slot = SLOTS[i % SLOTS.length];
		if (i > 0 && i % SLOTS.length === 0) pdf.addPage('letter', 'portrait');
		const envelope = drawEnvelope(recipientLines(address), flag);
		const image = slot.rotate ? rotated(envelope) : envelope;
		pdf.addImage(image.toDataURL('image/png'), 'PNG', slot.x, slot.y, slot.w, slot.h, undefined, 'FAST');
		pdf.setLineDashPattern([0.08, 0.06], 0);
		pdf.setDrawColor(190);
		pdf.setLineWidth(0.005);
		pdf.rect(slot.x, slot.y, slot.w, slot.h);
	});
	pdf.save(filename);
}
