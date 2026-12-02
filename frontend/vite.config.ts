import tailwindcss from '@tailwindcss/vite';
import { sveltekit } from '@sveltejs/kit/vite';
import { defineConfig } from 'vite';

export default defineConfig({
	plugins: [tailwindcss(), sveltekit()],
	server: process.env.VITE_POLL
		? { host: true, watch: { usePolling: true, interval: 300 } }
		: undefined
});
