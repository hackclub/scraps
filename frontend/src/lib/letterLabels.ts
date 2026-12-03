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

interface LetterArt {
	scrappy: HTMLImageElement | null;
	logo: HTMLImageElement | null;
}

function loadImage(src: string): Promise<HTMLImageElement | null> {
	return new Promise((resolve) => {
		const img = new Image();
		img.onload = () => resolve(img);
		img.onerror = () => resolve(null);
		img.src = src;
	});
}

async function loadArt(): Promise<LetterArt> {
	const [scrappy, logo] = await Promise.all([
		loadImage('/images/letter/scrappy.png'),
		loadImage('/images/letter/logo.png')
	]);
	return { scrappy, logo };
}

function countryName(country: string | null): string {
	const value = (country ?? '').trim();
	if (!/^[a-z]{2}$/i.test(value)) return value.toUpperCase();
	try {
		const name = new Intl.DisplayNames(['en'], { type: 'region' }).of(value.toUpperCase());
		return (name ?? value).toUpperCase();
	} catch {
		return value.toUpperCase();
	}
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
		countryName(a.country)
	]
		.map((l) => (l ?? '').trim())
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

const BUBBLE = { x: 1.95, y: 1.5, w: 3.75, h: 1.15, maxH: 1.6, radius: 0.13, padding: 0.2 };
const LINE_HEIGHT = 1.27;
const ADDRESS_FONT = "Consolas, Menlo, 'DejaVu Sans Mono', monospace";

function fitAddress(ctx: CanvasRenderingContext2D, lines: string[]) {
	const maxWidth = inch(BUBBLE.w - BUBBLE.padding * 2);
	const maxHeight = inch(BUBBLE.maxH - BUBBLE.padding);
	for (let points = 13; ; points -= 0.5) {
		const size = pt(points);
		ctx.font = `bold ${size}px ${ADDRESS_FONT}`;
		const wrapped = lines.flatMap((l) => wrap(ctx, l, maxWidth));
		const lineHeight = size * LINE_HEIGHT;
		const fits =
			wrapped.length * lineHeight <= maxHeight &&
			wrapped.every((l) => ctx.measureText(l).width <= maxWidth);
		if (fits || points <= 7) return { wrapped, lineHeight };
	}
}

function drawBubble(ctx: CanvasRenderingContext2D, height: number) {
	const left = inch(BUBBLE.x);
	const top = inch(BUBBLE.y);
	const right = inch(BUBBLE.x + BUBBLE.w);
	const bottom = top + height;
	const radius = inch(BUBBLE.radius);
	ctx.beginPath();
	ctx.moveTo(left + radius, top);
	ctx.arcTo(right, top, right, bottom, radius);
	ctx.arcTo(right, bottom, left, bottom, radius);
	ctx.arcTo(left, bottom, left, top, radius);
	ctx.lineTo(left, inch(2.38));
	ctx.lineTo(inch(1.58), inch(2.42));
	ctx.lineTo(left, inch(2.12));
	ctx.arcTo(left, top, right, top, radius);
	ctx.closePath();
	ctx.lineWidth = inch(0.03);
	ctx.lineJoin = 'round';
	ctx.stroke();
}

function drawArt(
	ctx: CanvasRenderingContext2D,
	img: HTMLImageElement | null,
	x: number,
	y: number,
	width: number
) {
	if (!img) return;
	const height = (img.naturalHeight / img.naturalWidth) * width;
	ctx.drawImage(img, inch(x), inch(y), inch(width), inch(height));
}

function drawEnvelope(lines: string[], art: LetterArt): HTMLCanvasElement {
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

	drawArt(ctx, art.scrappy, 0.35, 2.2, 1.15);
	drawArt(ctx, art.logo, 4.2, 3.28, 1.5);

	const { wrapped, lineHeight } = fitAddress(ctx, lines);
	const blockHeight = wrapped.length * lineHeight;
	const bubbleHeight = Math.max(inch(BUBBLE.h), blockHeight + inch(BUBBLE.padding));
	drawBubble(ctx, bubbleHeight);
	const textY = inch(BUBBLE.y) + (bubbleHeight - blockHeight) / 2 + lineHeight * 0.1;
	wrapped.forEach((l, i) =>
		ctx.fillText(l, inch(BUBBLE.x + BUBBLE.padding), textY + i * lineHeight)
	);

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

export async function downloadLetterLabels(addresses: LetterAddress[], filename: string) {
	if (addresses.length === 0) return;
	const [{ jsPDF }, art] = await Promise.all([import('jspdf'), loadArt()]);
	const page: [number, number] = [ENV_H_IN, ENV_W_IN];
	const pdf = new jsPDF({ unit: 'in', format: page, orientation: 'portrait' });
	addresses.forEach((address, i) => {
		if (i > 0) pdf.addPage(page, 'portrait');
		const label = rotated(drawEnvelope(recipientLines(address), art));
		pdf.addImage(label.toDataURL('image/png'), 'PNG', 0, 0, ENV_H_IN, ENV_W_IN, undefined, 'FAST');
	});
	pdf.save(filename);
}
