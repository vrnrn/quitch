// Serves the demo's app icons from this repo, cached by Cloudflare. Everything else is a static file.
const icons = 'https://raw.githubusercontent.com/vrnrn/quitch/957e5fb584faf75434b9a2b7289effc03bb56b4a/site/apps.avif'

export default {
  async fetch() {
    const found = await fetch(icons, { cf: { cacheEverything: true, cacheTtlByStatus: { '200-299': 31536000, '300-599': 0 } } })
    if (!found.ok) return new Response('Icons are unavailable', { status: 502 })
    return new Response(found.body, {
      headers: { 'Content-Type': 'image/avif', 'Cache-Control': 'public, max-age=604800', 'X-Content-Type-Options': 'nosniff' },
    })
  },
}
