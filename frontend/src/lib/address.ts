export interface ShippingAddress {
	firstName: string;
	lastName: string;
	address1: string;
	address2: string | null;
	city: string;
	state: string;
	postalCode: string;
	country: string;
	phone: string | null;
}

type AddressLines = Pick<
	ShippingAddress,
	'address1' | 'address2' | 'city' | 'state' | 'postalCode' | 'country'
>;

export function parseShippingAddress(raw: string | null): ShippingAddress | null {
	if (!raw) return null;
	try {
		return JSON.parse(raw);
	} catch {
		return null;
	}
}

export function countryName(country: string | null | undefined): string {
	const value = (country ?? '').trim();
	if (!/^[a-z]{2}$/i.test(value)) return value.toUpperCase();
	try {
		const name = new Intl.DisplayNames(['en'], { type: 'region' }).of(value.toUpperCase());
		return (name ?? value).toUpperCase();
	} catch {
		return value.toUpperCase();
	}
}

const COUNTRY_ALIASES: Record<string, string> = {
	USA: 'UNITED STATES',
	'UNITED STATES OF AMERICA': 'UNITED STATES'
};

function countryKey(country: string | null | undefined): string {
	const name = countryName(country);
	return (COUNTRY_ALIASES[name] ?? name).toLowerCase();
}

export function addressKey(a: Partial<AddressLines> | null): string {
	if (!a) return '';
	return [a.address1, a.address2, a.city, a.state, a.postalCode, countryKey(a.country)]
		.map((v) => (v ?? '').trim().toLowerCase())
		.join('|');
}

export function formatAddressLine(a: Partial<AddressLines>): string {
	return [a.address1, a.address2, a.city, a.state, a.postalCode, a.country]
		.filter(Boolean)
		.join(', ');
}

export function orderVerb(
	orderType: string,
	labels: { orderBought: string; orderWon: string; orderConsolation: string }
): string {
	if (orderType === 'purchase') return labels.orderBought;
	if (orderType === 'luck_win' || orderType === 'gachapon') return labels.orderWon;
	if (orderType === 'consolation') return labels.orderConsolation;
	return orderType;
}

export interface AddressConflict {
	id: number;
	itemName: string;
	orderType: string;
	createdAt: string;
	isFulfilled: boolean;
	address: string;
}

export interface PastOrder {
	id: number;
	status: string;
	orderType: string;
	createdAt: string;
	isFulfilled: boolean;
	itemName: string;
	shippingAddress: string | null;
}

export function findAddressConflicts(
	current: Partial<AddressLines> | null,
	orders: PastOrder[],
	excludeOrderId?: number
): AddressConflict[] {
	const key = addressKey(current);
	if (!key) return [];
	return orders.flatMap((o) => {
		if (o.id === excludeOrderId || o.status === 'cancelled' || o.status === 'deleted') return [];
		const a = parseShippingAddress(o.shippingAddress);
		const otherKey = addressKey(a);
		if (!a || !otherKey || otherKey === key) return [];
		return [
			{
				id: o.id,
				itemName: o.itemName,
				orderType: o.orderType,
				createdAt: o.createdAt,
				isFulfilled: o.isFulfilled,
				address: formatAddressLine(a)
			}
		];
	});
}

export function formatPasteLine(
	a: {
		[K in keyof ShippingAddress]?: string | null;
	},
	extra: { phone?: string | null; email?: string | null } = {}
): string {
	const name = [a.firstName, a.lastName].filter(Boolean).join(' ');
	const stateZip = [a.state, a.postalCode].filter(Boolean).join(' ');
	return [name, a.address1, a.address2, a.city, stateZip, a.country, extra.phone, extra.email]
		.map((v) => (v ?? '').trim())
		.filter(Boolean)
		.join(', ');
}
